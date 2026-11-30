/**
 * Minimal Chrome extension API fake for background/service-worker unit tests.
 *
 * Covers only the surface used by `apps/extension/background.js` and
 * `apps/extension/src/lib/*`:
 *   - chrome.storage.local/sync (callback API + onChanged)
 *   - chrome.runtime (onInstalled/onStartup/onMessage + sendMessage/lastError)
 *   - chrome.tabs (query/get/create/remove + onActivated/onUpdated)
 *   - chrome.alarms + chrome.action badge calls
 *
 * Callbacks fire on the next macrotask, matching Chrome's asynchronous contract.
 * No real browser, permissions, quota or serialization behavior is emulated.
 */

export type ChromeListener<Args extends unknown[] = unknown[]> = (...args: Args) => unknown;

export class FakeEvent<Args extends unknown[] = unknown[]> {
  private readonly listeners = new Set<ChromeListener<Args>>();

  addListener(listener: ChromeListener<Args>): void {
    this.listeners.add(listener);
  }

  removeListener(listener: ChromeListener<Args>): void {
    this.listeners.delete(listener);
  }

  hasListener(listener: ChromeListener<Args>): boolean {
    return this.listeners.has(listener);
  }

  get listenerCount(): number {
    return this.listeners.size;
  }

  all(): ChromeListener<Args>[] {
    return [...this.listeners];
  }

  async emit(...args: Args): Promise<void> {
    for (const listener of [...this.listeners]) {
      await listener(...args);
    }
  }
}

export type StorageValue = unknown;
export type StorageObject = Record<string, StorageValue>;
export type StorageChange = { oldValue?: StorageValue; newValue?: StorageValue };
export type StorageChanges = Record<string, StorageChange>;
export type StorageAreaName = "local" | "sync";
export type StorageMethod = "get" | "set" | "remove";

export type FakeTab = {
  id?: number;
  index?: number;
  active?: boolean;
  url?: string;
  title?: string;
  windowId?: number;
  [key: string]: unknown;
};

export type BadgeCall =
  | { kind: "text"; tabId?: number; text: string }
  | { kind: "color"; tabId?: number; color: string };

export type FakeRuntime = {
  id: string;
  lastError: { message?: string } | undefined;
  onInstalled: FakeEvent<[unknown]>;
  onStartup: FakeEvent<[]>;
  onMessage: FakeEvent<[unknown, unknown, (response?: unknown) => void]>;
  sendMessage: (message: unknown) => Promise<unknown>;
};

export type FakeChromeOptions = {
  tabs?: FakeTab[];
  local?: StorageObject;
  sync?: StorageObject;
};

export type FakeChromeEnv = {
  chrome: Record<string, unknown>;
  runtime: FakeRuntime;
  local: StorageObject;
  sync: StorageObject;
  tabs: FakeTab[];
  tabEvents: {
    onActivated: FakeEvent<[{ tabId?: number }]>;
    onUpdated: FakeEvent<[number, { url?: string; status?: string }, FakeTab | undefined]>;
  };
  alarmEvents: { onAlarm: FakeEvent<[{ name?: string }]> };
  badgeCalls: BadgeCall[];
  removedTabs: number[];
  createdTabs: Array<{ url: string }>;
  alarms: Array<{ name: string; info?: unknown }>;
  tabQueries: unknown[];
  dispatchMessage: (message: unknown) => Promise<unknown>;
  failNextStorage: (method: StorageMethod, message: string) => void;
  setStorage: (area: StorageAreaName, data: StorageObject) => Promise<void>;
  emitStorageChanged: (changes: StorageChanges, area: StorageAreaName) => Promise<void>;
};

function clone<T>(value: T): T {
  if (value === undefined) return value;
  return structuredClone(value);
}

function selectKeys(state: StorageObject, keys: unknown): StorageObject {
  const out: StorageObject = {};
  if (keys == null) {
    for (const [key, value] of Object.entries(state)) out[key] = clone(value);
    return out;
  }
  if (typeof keys === "string") {
    if (keys in state) out[keys] = clone(state[keys]);
    return out;
  }
  if (Array.isArray(keys)) {
    for (const key of keys) {
      if (typeof key === "string" && key in state) out[key] = clone(state[key]);
    }
    return out;
  }
  if (typeof keys === "object") {
    for (const [key, fallback] of Object.entries(keys as Record<string, unknown>)) {
      out[key] = key in state ? clone(state[key]) : clone(fallback);
    }
  }
  return out;
}

export function createFakeChrome(options: FakeChromeOptions = {}): FakeChromeEnv {
  const local: StorageObject = clone(options.local ?? {});
  const sync: StorageObject = clone(options.sync ?? {});
  const tabs: FakeTab[] = clone(options.tabs ?? []);
  const badgeCalls: BadgeCall[] = [];
  const removedTabs: number[] = [];
  const createdTabs: Array<{ url: string }> = [];
  const alarms: Array<{ name: string; info?: unknown }> = [];
  const tabQueries: unknown[] = [];
  const storageChanged = new FakeEvent<[StorageChanges, StorageAreaName]>();

  let nextStorageError: { method: StorageMethod; message: string } | null = null;

  const runtime: FakeRuntime = {
    id: "fake-extension",
    lastError: undefined,
    onInstalled: new FakeEvent(),
    onStartup: new FakeEvent(),
    onMessage: new FakeEvent(),
    sendMessage: (message: unknown) => dispatchMessage(message),
  };

  function takeStorageError(method: StorageMethod): boolean {
    if (nextStorageError && nextStorageError.method === method) {
      runtime.lastError = { message: nextStorageError.message };
      nextStorageError = null;
      return true;
    }
    runtime.lastError = undefined;
    return false;
  }

  function clearStorageError(hadError: boolean): void {
    if (hadError) runtime.lastError = undefined;
  }

  function createArea(area: StorageAreaName, state: StorageObject) {
    const get = (keys: unknown, callback?: (items: StorageObject) => void): void | Promise<StorageObject> => {
      const run = (): StorageObject => {
        const hadError = takeStorageError("get");
        const items = selectKeys(state, keys);
        try {
          callback?.(items);
        } finally {
          clearStorageError(hadError);
        }
        return items;
      };
      if (callback) {
        setTimeout(run, 0);
        return;
      }
      return new Promise<StorageObject>((resolve) => setTimeout(() => resolve(selectKeys(state, keys)), 0));
    };

    const set = (data: StorageObject, callback?: () => void): void | Promise<void> => {
      const changes: StorageChanges = {};
      for (const [key, value] of Object.entries(data)) {
        changes[key] = { oldValue: clone(state[key]), newValue: clone(value) };
        state[key] = clone(value);
      }
      const run = (): void => {
        const hadError = takeStorageError("set");
        try {
          callback?.();
        } finally {
          clearStorageError(hadError);
        }
        if (!hadError) void storageChanged.emit(changes, area);
      };
      if (callback) {
        setTimeout(run, 0);
        return;
      }
      return new Promise<void>((resolve) => setTimeout(() => { run(); resolve(); }, 0));
    };

    const remove = (keys: string | string[], callback?: () => void): void | Promise<void> => {
      const list = Array.isArray(keys) ? keys : [keys];
      const changes: StorageChanges = {};
      for (const key of list) {
        if (!(key in state)) continue;
        changes[key] = { oldValue: clone(state[key]) };
        delete state[key];
      }
      const run = (): void => {
        const hadError = takeStorageError("remove");
        try {
          callback?.();
        } finally {
          clearStorageError(hadError);
        }
        if (!hadError) void storageChanged.emit(changes, area);
      };
      if (callback) {
        setTimeout(run, 0);
        return;
      }
      return new Promise<void>((resolve) => setTimeout(() => { run(); resolve(); }, 0));
    };

    return { get, set, remove };
  }

  const tabsApi = {
    onActivated: new FakeEvent<[{ tabId?: number }]>(),
    onUpdated: new FakeEvent<[number, { url?: string; status?: string }, FakeTab | undefined]>(),

    query(query: { active?: boolean; currentWindow?: boolean; url?: string } | undefined, callback?: (found: FakeTab[]) => void) {
      tabQueries.push(clone(query));
      let found = [...tabs];
      if (query?.active) found = found.filter((tab) => tab.active);
      if (query?.currentWindow) found = found.filter((tab) => tab.windowId == null || tab.windowId === 1);
      if (typeof query?.url === "string") found = found.filter((tab) => tab.url === query.url);
      const result = found.map((tab) => clone(tab));
      if (callback) {
        setTimeout(() => callback(result), 0);
        return;
      }
      return Promise.resolve(result);
    },

    get(id: number, callback?: (tab: FakeTab | undefined) => void) {
      const tab = tabs.find((item) => item.id === id);
      if (!tab) runtime.lastError = { message: `No tab with id: ${id}.` };
      const result = tab ? clone(tab) : undefined;
      if (callback) {
        setTimeout(() => {
          try {
            callback(result);
          } finally {
            runtime.lastError = undefined;
          }
        }, 0);
        return;
      }
      return Promise.resolve(result);
    },

    create(createProps: { url?: string }, callback?: (tab: FakeTab) => void) {
      const url = typeof createProps?.url === "string" ? createProps.url : "";
      createdTabs.push({ url });
      const tab: FakeTab = {
        id: 1000 + tabs.length,
        index: tabs.length,
        active: true,
        url,
        windowId: 1,
      };
      tabs.push(tab);
      const result = clone(tab);
      if (callback) {
        setTimeout(() => callback(result), 0);
        return;
      }
      return Promise.resolve(result);
    },

    remove(id: number, callback?: () => void) {
      removedTabs.push(id);
      const index = tabs.findIndex((tab) => tab.id === id);
      if (index < 0) {
        runtime.lastError = { message: `No tab with id: ${id}.` };
        if (callback) {
          setTimeout(() => {
            try {
              callback();
            } finally {
              runtime.lastError = undefined;
            }
          }, 0);
          return;
        }
        return Promise.reject(new Error(`No tab with id: ${id}.`));
      }
      tabs.splice(index, 1);
      if (callback) {
        setTimeout(() => callback(), 0);
        return;
      }
      return Promise.resolve();
    },
  };

  async function dispatchMessage(message: unknown): Promise<unknown> {
    let response: unknown;
    let responded = false;
    for (const listener of runtime.onMessage.all()) {
      const result = listener(message, { id: "fake-popup" }, (value?: unknown) => {
        response = value;
        responded = true;
      });
      if (result === true) {
        await new Promise((resolve) => setTimeout(resolve, 0));
        if (responded) break;
      }
      if (responded) break;
    }
    return response;
  }

  const localArea = createArea("local", local);
  const syncArea = createArea("sync", sync);
  const alarmEvent = new FakeEvent<[{ name?: string }]>();

  const chrome: Record<string, unknown> = {
    runtime,
    storage: {
      local: localArea,
      sync: syncArea,
      onChanged: storageChanged,
    },
    tabs: tabsApi,
    alarms: {
      onAlarm: alarmEvent,
      create(name: string, info?: unknown) {
        alarms.push({ name, info: clone(info) });
      },
    },
    action: {
      async setBadgeText(args: { tabId?: number; text?: string }) {
        badgeCalls.push({ kind: "text", tabId: args?.tabId, text: args?.text ?? "" });
      },
      async setBadgeBackgroundColor(args: { tabId?: number; color?: string }) {
        badgeCalls.push({ kind: "color", tabId: args?.tabId, color: args?.color ?? "" });
      },
    },
  };

  return {
    chrome,
    runtime,
    local,
    sync,
    tabs,
    tabEvents: { onActivated: tabsApi.onActivated, onUpdated: tabsApi.onUpdated },
    alarmEvents: { onAlarm: alarmEvent },
    badgeCalls,
    removedTabs,
    createdTabs,
    alarms,
    tabQueries,
    dispatchMessage,
    failNextStorage(method: StorageMethod, message: string) {
      nextStorageError = { method, message };
    },
    setStorage(area: StorageAreaName, data: StorageObject) {
      const target = area === "local" ? localArea : syncArea;
      return new Promise<void>((resolve) => {
        target.set(data, () => resolve());
      });
    },
    emitStorageChanged(changes: StorageChanges, area: StorageAreaName) {
      return storageChanged.emit(changes, area);
    },
  };
}
