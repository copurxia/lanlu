import { afterEach, describe, expect, it, vi } from "vitest";

import { chromeCall, chromeCallVoid } from "~/lib/chrome-api";
import { createChromeStorage } from "~/lib/chrome-zustand-storage";
import { loadSettings, saveSettings } from "~/lib/storage";
import { getCurrentTab, getTabsForScope, openInNewTab } from "~/lib/tabs";
import { getSourceSearchCandidates, normalizeUrl } from "~/lib/url";

import { createFakeChrome, type FakeChromeEnv, type FakeTab } from "./fakes/chrome";
import { waitFor } from "./background-harness";

const SETTINGS = {
  serverUrl: "http://lanlu.test",
  token: "test-token",
  categoryId: "2",
  autoCloseTabOnComplete: true,
};

function useChrome(options: Parameters<typeof createFakeChrome>[0] = {}): FakeChromeEnv {
  const env = createFakeChrome(options);
  vi.stubGlobal("chrome", env.chrome);
  return env;
}

function storageGet(area: "local" | "sync", key: string, callback: (items: Record<string, unknown>) => void) {
  const chromeApi = chrome as unknown as {
    storage: Record<"local" | "sync", { get: (keys: string, cb: (items: Record<string, unknown>) => void) => void }>;
  };
  chromeApi.storage[area].get(key, callback);
}

function storageSet(area: "local" | "sync", data: Record<string, unknown>, callback: () => void) {
  const chromeApi = chrome as unknown as {
    storage: Record<"local" | "sync", { set: (items: Record<string, unknown>, cb: () => void) => void }>;
  };
  chromeApi.storage[area].set(data, callback);
}

function storageRemove(area: "local" | "sync", key: string, callback: () => void) {
  const chromeApi = chrome as unknown as {
    storage: Record<"local" | "sync", { remove: (keys: string, cb: () => void) => void }>;
  };
  chromeApi.storage[area].remove(key, callback);
}

afterEach(() => {
  vi.unstubAllGlobals();
});

describe("chrome-api callback wrappers", () => {
  it("resolves callback values and rejects chrome.runtime.lastError", async () => {
    const env = useChrome({ local: { alpha: 1 } });

    await expect(
      chromeCall<Record<string, unknown>>((callback) => storageGet("local", "alpha", callback))
    ).resolves.toEqual({ alpha: 1 });

    env.failNextStorage("get", "QUOTA_BYTES quota exceeded");
    await expect(
      chromeCall<Record<string, unknown>>((callback) => storageGet("local", "alpha", callback))
    ).rejects.toThrow("QUOTA_BYTES quota exceeded");

    await expect(
      chromeCallVoid((callback) => storageSet("local", { beta: 2 }, callback))
    ).resolves.toBeUndefined();
    await expect(
      chromeCallVoid((callback) => storageRemove("local", "beta", callback))
    ).resolves.toBeUndefined();
  });

  it("rejects when the invoke function throws synchronously", async () => {
    useChrome();
    await expect(
      chromeCall(() => {
        throw new Error("sync boom");
      })
    ).rejects.toThrow("sync boom");
    await expect(
      chromeCallVoid(() => {
        throw new Error("void boom");
      })
    ).rejects.toThrow("void boom");
  });
});

describe("extension settings storage", () => {
  it("loads local settings and normalizes missing fields", async () => {
    useChrome({ local: { lanlu_settings: { serverUrl: "http://local.test", token: "abc" } } });
    await expect(loadSettings()).resolves.toEqual({
      serverUrl: "http://local.test",
      token: "abc",
      categoryId: "",
      autoCloseTabOnComplete: false,
    });
  });

  it("migrates legacy sync settings into local storage and clears sync", async () => {
    const env = useChrome({ sync: { lanlu_settings: SETTINGS } });
    await expect(loadSettings()).resolves.toEqual(SETTINGS);
    await waitFor(() => env.local.lanlu_settings != null, "local settings migration");
    expect(env.local.lanlu_settings).toEqual(SETTINGS);
    expect(env.sync.lanlu_settings).toBeUndefined();
  });

  it("returns defaults when nothing is stored", async () => {
    useChrome();
    await expect(loadSettings()).resolves.toEqual({
      serverUrl: "",
      token: "",
      categoryId: "",
      autoCloseTabOnComplete: false,
    });
  });

  it("saves settings to local and removes the legacy sync copy", async () => {
    const env = useChrome({ sync: { lanlu_settings: { ...SETTINGS, token: "legacy" } } });
    await saveSettings(SETTINGS);
    expect(env.local.lanlu_settings).toEqual(SETTINGS);
    expect(env.sync.lanlu_settings).toBeUndefined();
  });

  it("treats a non-object stored value as absent", async () => {
    useChrome({ local: { lanlu_settings: "broken" } });
    await expect(loadSettings()).resolves.toEqual({
      serverUrl: "",
      token: "",
      categoryId: "",
      autoCloseTabOnComplete: false,
    });
  });
});

describe("chrome zustand storage adapter", () => {
  it("reads strings, serializes objects and writes through chrome.storage", async () => {
    useChrome({ local: { raw: "plain", object: { a: 1 } } });
    const storage = createChromeStorage("local");

    await expect(storage.getItem("raw")).resolves.toBe("plain");
    await expect(storage.getItem("object")).resolves.toBe('{"a":1}');
    await expect(storage.getItem("absent")).resolves.toBeNull();

    await storage.setItem("next", '{"b":2}');
    expect((await storage.getItem("next"))).toBe('{"b":2}');

    await storage.removeItem("next");
    await expect(storage.getItem("next")).resolves.toBeNull();
  });
});

describe("tabs helpers", () => {
  const tabs: FakeTab[] = [
    { id: 1, index: 0, active: false, url: "https://left.test/" },
    { id: 2, index: 1, active: true, url: "https://active.test/" },
    { id: 3, index: 2, active: false, url: "https://right-1.test/" },
    { id: 4, index: 3, active: false, url: "https://right-2.test/" },
  ];

  it("selects current/left/right tabs around the active tab", async () => {
    useChrome({ tabs });
    await expect(getTabsForScope("current")).resolves.toMatchObject([{ id: 2 }]);
    await expect(getTabsForScope("left")).resolves.toMatchObject([{ id: 1 }]);
    await expect(getTabsForScope("right")).resolves.toMatchObject([{ id: 3 }, { id: 4 }]);
    await expect(getCurrentTab()).resolves.toMatchObject({ id: 2 });
  });

  it("throws a actionable error when there is no active tab", async () => {
    useChrome({ tabs: [{ id: 1, index: 0, active: false, url: "https://left.test/" }] });
    await expect(getCurrentTab()).rejects.toThrow("未找到当前活动标签页");
    await expect(getTabsForScope("current")).rejects.toThrow("未找到当前活动标签页");
  });

  it("opens URLs in a new tab", async () => {
    const env = useChrome();
    await openInNewTab("https://example.com/new");
    expect(env.createdTabs).toEqual([{ url: "https://example.com/new" }]);
  });

  it("fails fast when chrome.tabs is unavailable", async () => {
    vi.stubGlobal("chrome", undefined);
    await expect(getCurrentTab()).rejects.toThrow("无法访问 chrome.tabs");
    await expect(openInNewTab("https://example.com")).rejects.toThrow("无法打开新标签页");
  });
});

describe("url helpers", () => {
  it("normalizes server URLs by trimming and dropping one trailing slash", () => {
    expect(normalizeUrl(" http://lanlu.test/ ")).toBe("http://lanlu.test");
    expect(normalizeUrl("http://lanlu.test")).toBe("http://lanlu.test");
  });

  it("builds source search candidates", () => {
    expect(getSourceSearchCandidates("https://example.com/watch/1?x=1")).toEqual([
      "https://example.com/watch/1?x=1",
      "example.com/watch/1?x=1",
    ]);
    expect(getSourceSearchCandidates("https://example.com/a/")).toEqual([
      "https://example.com/a/",
      "https://example.com/a",
      "example.com/a/",
      "example.com/a",
    ]);
    expect(getSourceSearchCandidates("not a url")).toEqual([]);
  });
});
