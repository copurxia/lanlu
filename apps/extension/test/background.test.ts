import { describe, expect, it } from "vitest";

import {
  loadBackground,
  persistedQueue,
  queueEntries,
  waitFor,
  type BackgroundApi,
  type LoadedBackground,
  type QueueEntry,
  type SseEvent,
} from "./background-harness";
import { authHeader, jsonResponse, sseResponse } from "./fakes/fetch";

const SETTINGS = {
  serverUrl: "http://lanlu.test",
  token: "test-token",
  categoryId: "1",
  autoCloseTabOnComplete: false,
};

const TAB_URL = "https://example.com/watch/1";

function entry(overrides: Partial<QueueEntry> = {}): QueueEntry {
  return {
    id: "q1",
    url: TAB_URL,
    status: "running",
    createdAt: 1,
    updatedAt: 1,
    ...overrides,
  };
}

function runningDetail(id: number, progress = 0) {
  return { id, status: "running", progress, message: "running", phase: "downloading", result: "" };
}

function completedDetail(id: number, result: string) {
  return { id, status: "completed", progress: 100, message: "下载完成", phase: "downloaded", result };
}

type Route = (url: string) => Response | Promise<Response>;

function taskRouter(options: {
  detail?: (id: number, calls: number) => unknown;
  stream?: (id: number, calls: number) => Response;
} = {}): Route {
  const detailCalls = new Map<number, number>();
  const streamCalls = new Map<number, number>();
  return (url: string) => {
    const streamMatch = url.match(/\/api\/admin\/taskpool\/(\d+)\/stream$/);
    if (streamMatch) {
      const id = Number(streamMatch[1]);
      const calls = (streamCalls.get(id) ?? 0) + 1;
      streamCalls.set(id, calls);
      return options.stream ? options.stream(id, calls) : sseResponse([]);
    }
    const detailMatch = url.match(/\/api\/admin\/taskpool\/(\d+)$/);
    if (detailMatch) {
      const id = Number(detailMatch[1]);
      const calls = (detailCalls.get(id) ?? 0) + 1;
      detailCalls.set(id, calls);
      if (options.detail) return jsonResponse(options.detail(id, calls));
      return jsonResponse(runningDetail(id));
    }
    throw new Error(`unexpected fetch: ${url}`);
  };
}

function streamEvent(task: Record<string, unknown>, eventType = "task"): SseEvent {
  return {
    event: "task",
    data: JSON.stringify({
      v: 2,
      event_type: eventType,
      task,
      stream: { mode: "delta", log_tail: "", log_delta: "", log_bytes: 0 },
    }),
  };
}

function lastBadge(bg: LoadedBackground) {
  const calls = bg.env.badgeCalls;
  return {
    text: calls.filter((call) => call.kind === "text").at(-1),
    color: calls.filter((call) => call.kind === "color").at(-1),
  };
}

describe("background service worker wiring", () => {
  it("registers MV3 listeners and the SSE keepalive alarm on load", async () => {
    const bg = await loadBackground();
    expect(bg.env.runtime.onInstalled.listenerCount).toBe(1);
    expect(bg.env.runtime.onStartup.listenerCount).toBe(1);
    expect(bg.env.runtime.onMessage.listenerCount).toBe(1);
    expect(bg.env.tabEvents.onActivated.listenerCount).toBe(1);
    expect(bg.env.tabEvents.onUpdated.listenerCount).toBe(1);
    expect(bg.env.alarmEvents.onAlarm.listenerCount).toBe(1);
    expect(bg.env.alarms).toEqual([{ name: "sse-sync", info: { periodInMinutes: 0.5 } }]);
    expect(bg.fetchCalls).toHaveLength(0);
  });

  it("answers lanlu_poll_now and ignores unknown messages", async () => {
    const bg = await loadBackground();
    await expect(bg.env.dispatchMessage({ type: "lanlu_poll_now" })).resolves.toEqual({ ok: 1 });
    await expect(bg.env.dispatchMessage({ type: "not_a_lanlu_message" })).resolves.toBeUndefined();
    await expect(bg.env.dispatchMessage(null)).resolves.toBeUndefined();
    await expect(bg.env.dispatchMessage("lanlu_poll_now")).resolves.toBeUndefined();
  });

  it("starts SSE sync and refreshes the badge when the popup sends lanlu_poll_now", async () => {
    const bg = await loadBackground({
      tabs: [{ id: 1, index: 0, active: true, url: TAB_URL }],
      fetch: taskRouter(),
    });
    // Seed storage directly: this bypasses storage.onChanged so the message is the only trigger.
    bg.env.local.lanlu_settings = { ...SETTINGS };
    bg.env.local.lanlu_download_queue = persistedQueue([entry({ downloadTaskId: 10 })]);

    await expect(bg.env.dispatchMessage({ type: "lanlu_poll_now" })).resolves.toEqual({ ok: 1 });

    const streamCall = await waitFor(
      () => bg.fetchCalls.find((call) => call.url.endsWith("/api/admin/taskpool/10/stream")),
      "SSE stream subscription"
    );
    expect(authHeader(streamCall.init)).toBe(`Bearer ${SETTINGS.token}`);
    await waitFor(() => bg.api.sseState().connections.includes("q1:download:10"), "tracked SSE connection");
    await waitFor(() => lastBadge(bg).text?.text === "↓", "badge refresh from poll message");
    bg.api.closeAllSseConnections();
  });
});

describe("background badge decisions", () => {
  async function badgeFor(options: {
    status?: string;
    settings?: Record<string, unknown> | null;
    tabUrl?: string;
    cache?: Record<string, unknown>;
    withTab?: boolean;
  }) {
    const local: Record<string, unknown> = {};
    if (options.settings !== null) local.lanlu_settings = options.settings ?? SETTINGS;
    if (options.status) local.lanlu_download_queue = persistedQueue([entry({ status: options.status })]);
    if (options.cache) local.lanlu_tab_status_cache = options.cache;
    const tabUrl = options.tabUrl ?? TAB_URL;
    const bg = await loadBackground({
      local,
      tabs: options.withTab === false ? [] : [{ id: 1, index: 0, active: true, url: tabUrl }],
    });
    await bg.env.tabEvents.onActivated.emit({ tabId: 1 });
    await bg.flush();
    return lastBadge(bg);
  }

  it("maps active queue entries to downloading/done/error badges", async () => {
    await expect(badgeFor({ status: "running" })).resolves.toEqual({
      text: { kind: "text", tabId: 1, text: "↓" },
      color: { kind: "color", tabId: 1, color: "#2563eb" },
    });
    await expect(badgeFor({ status: "completed" })).resolves.toEqual({
      text: { kind: "text", tabId: 1, text: "✓" },
      color: { kind: "color", tabId: 1, color: "#16a34a" },
    });
    await expect(badgeFor({ status: "failed" })).resolves.toEqual({
      text: { kind: "text", tabId: 1, text: "!" },
      color: { kind: "color", tabId: 1, color: "#dc2626" },
    });
  });

  it("falls back to the tab status cache when the queue has no entry", async () => {
    const saved = await badgeFor({ cache: { [TAB_URL]: { status: "saved" } } });
    expect(saved.text?.text).toBe("✓");
    expect(saved.color?.color).toBe("#16a34a");

    const notSaved = await badgeFor({ cache: { [TAB_URL]: { status: "not_saved" } } });
    expect(notSaved.text?.text).toBe("?");
    expect(notSaved.color?.color).toBe("#6b7280");

    const failed = await badgeFor({ cache: { [TAB_URL]: { status: "error" } } });
    expect(failed.text?.text).toBe("!");
    expect(failed.color?.color).toBe("#dc2626");
  });

  it("marks unvisited http tabs as not saved", async () => {
    const badge = await badgeFor({});
    expect(badge.text?.text).toBe("?");
    expect(badge.color?.color).toBe("#6b7280");
  });

  it("clears the badge when settings are incomplete or the tab is not http(s)", async () => {
    expect((await badgeFor({ settings: null, status: "running" })).text?.text).toBe("");
    expect((await badgeFor({ tabUrl: "chrome://extensions" })).text?.text).toBe("");
    expect((await badgeFor({ tabUrl: "about:blank" })).text?.text).toBe("");
  });

  it("does nothing when the activated tab no longer exists", async () => {
    const bg = await loadBackground({
      local: { lanlu_settings: SETTINGS, lanlu_download_queue: persistedQueue([entry()]) },
    });
    await bg.env.tabEvents.onActivated.emit({ tabId: 99 });
    await bg.flush();
    expect(bg.env.badgeCalls).toHaveLength(0);
  });

  it("recomputes the badge from changeInfo.url and tab url on update", async () => {
    const bg = await loadBackground({
      local: { lanlu_settings: SETTINGS, lanlu_download_queue: persistedQueue([entry()]) },
      tabs: [{ id: 1, index: 0, active: true, url: TAB_URL }],
    });
    await bg.env.tabEvents.onUpdated.emit(1, { url: TAB_URL }, { id: 1, url: TAB_URL });
    expect(lastBadge(bg).text?.text).toBe("↓");

    await bg.env.tabEvents.onUpdated.emit(1, { status: "complete" }, { id: 1, url: "chrome://settings" });
    expect(lastBadge(bg).text?.text).toBe("");
  });

  it("refreshes the badge on runtime install/startup and on storage changes", async () => {
    const bg = await loadBackground({
      tabs: [{ id: 1, index: 0, active: true, url: TAB_URL }],
    });
    await bg.env.runtime.onInstalled.emit({ reason: "install" });
    await waitFor(() => lastBadge(bg).text?.text === "", "badge clear on install without settings");

    bg.env.local.lanlu_settings = { ...SETTINGS };
    await bg.env.runtime.onStartup.emit();
    await waitFor(() => lastBadge(bg).text?.text === "?", "badge refresh on startup with settings");

    await bg.env.setStorage("local", { lanlu_tab_status_cache: { [TAB_URL]: { status: "saved" } } });
    await waitFor(() => lastBadge(bg).text?.text === "✓", "badge refresh from storage.onChanged");
  });

  it("re-syncs SSE when the sse-sync alarm fires", async () => {
    const bg = await loadBackground({
      tabs: [{ id: 1, index: 0, active: true, url: TAB_URL }],
      fetch: taskRouter(),
    });
    bg.env.local.lanlu_settings = { ...SETTINGS };
    bg.env.local.lanlu_download_queue = persistedQueue([entry({ downloadTaskId: 10 })]);

    await bg.env.alarmEvents.onAlarm.emit({ name: "other-alarm" });
    await bg.flush();
    expect(bg.fetchCalls).toHaveLength(0);

    await bg.env.alarmEvents.onAlarm.emit({ name: "sse-sync" });
    await waitFor(
      () => bg.fetchCalls.some((call) => call.url.endsWith("/api/admin/taskpool/10/stream")),
      "alarm-triggered SSE sync"
    );
    bg.api.closeAllSseConnections();
  });
});

describe("background auto-close", () => {
  async function runCompletedDownload(options: {
    autoClose: boolean;
    tabId?: number;
    presentTabs?: number[];
  }): Promise<{ bg: LoadedBackground; api: BackgroundApi }> {
    const tabId = options.tabId ?? 5;
    const bg = await loadBackground({
      local: {
        lanlu_settings: { ...SETTINGS, autoCloseTabOnComplete: options.autoClose },
        lanlu_download_queue: persistedQueue([entry({ downloadTaskId: 10, tabId })]),
      },
      tabs: (options.presentTabs ?? [tabId]).map((id, index) => ({
        id,
        index,
        active: index === 0,
        url: TAB_URL,
      })),
      fetch: taskRouter({
        detail: (id, calls) =>
          calls === 0 && id === 10
            ? runningDetail(10)
            : completedDetail(10, '{"task_id":103,"callback_task_id":104}'),
      }),
    });
    await bg.api.handleSseEvent(
      "q1",
      "download",
      streamEvent({ id: 10, status: "completed", progress: 100, message: "下载完成", result: "" })
    );
    return { bg, api: bg.api };
  }

  it("closes the source tab once when autoCloseTabOnComplete is enabled", async () => {
    const { bg } = await runCompletedDownload({ autoClose: true });
    await waitFor(() => bg.env.removedTabs.includes(5), "tab removal");
    const [stored] = queueEntries(bg.env.local.lanlu_download_queue as string);
    expect(stored).toMatchObject({
      id: "q1",
      status: "completed",
      downloadCompleted: true,
      downloadProgress: 100,
      scanTaskId: 103,
      callbackTaskId: 104,
    });

    await bg.api.handleSseEvent(
      "q1",
      "download",
      streamEvent({ id: 10, status: "completed", progress: 100, message: "下载完成", result: "" })
    );
    await bg.flush();
    expect(bg.env.removedTabs).toHaveLength(1);
  });

  it("leaves the tab open when auto-close is disabled", async () => {
    const { bg } = await runCompletedDownload({ autoClose: false });
    await bg.flush(20);
    expect(bg.env.removedTabs).toHaveLength(0);
  });

  it("treats an already-missing tab as a successful close", async () => {
    const { bg } = await runCompletedDownload({ autoClose: true, presentTabs: [] });
    await waitFor(() => bg.env.removedTabs.includes(5), "attempted tab removal");
    expect(bg.api.autoCloseHandled()).toContain("q1");
  });
});

describe("background SSE connections", () => {
  async function seedAfterLoad(bg: LoadedBackground, overrides: Partial<QueueEntry> = {}) {
    bg.env.local.lanlu_settings = { ...SETTINGS };
    bg.env.local.lanlu_download_queue = persistedQueue([entry({ downloadTaskId: 10, ...overrides })]);
  }

  it("streams task events into the queue with the configured Authorization header", async () => {
    const bg = await loadBackground({
      fetch: taskRouter({
        stream: () => sseResponse([{ event: "task", data: JSON.stringify({
          v: 2,
          event_type: "task_changed",
          task: { id: 10, status: "running", progress: 55, message: "half", result: "" },
          stream: { mode: "delta", log_tail: "", log_delta: "", log_bytes: 0 },
        }) }]),
      }),
    });
    await seedAfterLoad(bg);
    const connection = bg.api.createSseConnection(
      { serverUrl: SETTINGS.serverUrl, token: SETTINGS.token },
      "q1",
      10,
      "download"
    );
    await waitFor(() => {
      const [stored] = queueEntries(bg.env.local.lanlu_download_queue as string);
      return stored?.downloadProgress === 55;
    }, "queue progress from SSE");
    const streamCall = bg.fetchCalls.find((call) => call.url.endsWith("/stream"));
    expect(authHeader(streamCall!.init)).toBe(`Bearer ${SETTINGS.token}`);
    expect(bg.api.sseState().connections).toContain("q1:download:10");
    connection.close();
    bg.api.closeAllSseConnections();
  });

  it("closes the connection and resyncs after a done event", async () => {
    const bg = await loadBackground({
      fetch: taskRouter({
        detail: (id, calls) =>
          calls === 0 && id === 10
            ? runningDetail(10)
            : completedDetail(10, '{"task_id":103}'),
        stream: () => sseResponse([
          {
            event: "done",
            data: JSON.stringify({
              v: 2,
              event_type: "task_changed",
              task: { id: 10, status: "completed", progress: 100, message: "下载完成", result: "" },
              stream: { mode: "delta", log_tail: "", log_delta: "", log_bytes: 0 },
            }),
          },
        ]),
      }),
    });
    await seedAfterLoad(bg);
    bg.api.createSseConnection({ serverUrl: SETTINGS.serverUrl, token: SETTINGS.token }, "q1", 10, "download");
    await waitFor(() => {
      const [stored] = queueEntries(bg.env.local.lanlu_download_queue as string);
      return stored?.status === "completed" && stored?.scanTaskId === 103;
    }, "queue completion from done event");
    await waitFor(() => !bg.api.sseState().connections.includes("q1:download:10"), "connection cleanup after done");
    bg.api.closeAllSseConnections();
  });

  it("retries a failed stream subscription", async () => {
    const bg = await loadBackground({
      fetch: taskRouter({
        stream: (id, calls) =>
          calls === 1
            ? jsonResponse({ error: "boom" }, 500)
            : sseResponse([
                {
                  event: "task",
                  data: JSON.stringify({
                    v: 2,
                    event_type: "task_changed",
                    task: { id, status: "running", progress: 12, message: "retry", result: "" },
                    stream: { mode: "delta", log_tail: "", log_delta: "", log_bytes: 0 },
                  }),
                },
              ]),
      }),
    });
    await seedAfterLoad(bg);
    bg.api.createSseConnection({ serverUrl: SETTINGS.serverUrl, token: SETTINGS.token }, "q1", 10, "download");
    await waitFor(
      () => bg.fetchCalls.filter((call) => call.url.endsWith("/stream")).length >= 2,
      "SSE retry after HTTP 500"
    );
    await waitFor(() => bg.api.sseState().connections.includes("q1:download:10"), "retried connection");
    bg.api.closeAllSseConnections();
  });
});

describe("background settings resolution", () => {
  it("prefers local settings and falls back to legacy sync storage", async () => {
    const localOnly = await loadBackground({
      local: { lanlu_settings: { ...SETTINGS, token: "test-token" } },
      sync: { lanlu_settings: { ...SETTINGS, token: "sync-token" } },
    });
    await expect(localOnly.api.getAuth()).resolves.toEqual({ serverUrl: SETTINGS.serverUrl, token: "test-token" });
    await expect(localOnly.api.getAuthConfigured()).resolves.toBe(true);

    const syncOnly = await loadBackground({ sync: { lanlu_settings: { ...SETTINGS, token: "sync-token" } } });
    await expect(syncOnly.api.getAuth()).resolves.toEqual({ serverUrl: SETTINGS.serverUrl, token: "sync-token" });

    const empty = await loadBackground();
    await expect(empty.api.readSettingsRaw()).resolves.toBeNull();
    await expect(empty.api.getAuth()).resolves.toBeNull();
    await expect(empty.api.getAuthConfigured()).resolves.toBe(false);
  });

  it("rejects incomplete or non-string credentials", async () => {
    const bg = await loadBackground({
      local: { lanlu_settings: { serverUrl: SETTINGS.serverUrl, token: "   " } },
    });
    await expect(bg.api.getAuth()).resolves.toBeNull();
    await expect(bg.api.getAuthConfigured()).resolves.toBe(false);
  });
});
