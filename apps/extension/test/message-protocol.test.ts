import { readFileSync } from "node:fs";

import { afterEach, describe, expect, it, vi } from "vitest";

import {
  loadBackground,
  persistedQueue,
  queueEntries,
  waitFor,
  type QueueEntry,
} from "./background-harness";
import { createFakeChrome } from "./fakes/chrome";
import { jsonResponse, sseResponse } from "./fakes/fetch";

type SseFixtureCase = {
  name: string;
  kind: "download" | "callback" | "scan";
  autoClose?: boolean;
  entry: QueueEntry;
  streamEvent: Record<string, unknown>;
  detail: Record<string, unknown>;
  expected: Record<string, unknown>;
  expectedAbsent?: string[];
};

type ProtocolFixture = {
  version: number;
  settings: {
    serverUrl: string;
    token: string;
    categoryId: string;
    autoCloseTabOnComplete: boolean;
  };
  popupToBackground: {
    pollNow: { request: unknown; response: unknown };
    unknownType: { request: unknown; response: unknown };
  };
  storage: {
    queueKey: string;
    settingsKey: string;
    statusCacheKey: string;
    persistedQueue: { state: { entries: QueueEntry[] }; version: number };
  };
  sse: SseFixtureCase[];
};

const fixture = JSON.parse(
  readFileSync(new URL("./fixtures/message-protocol.json", import.meta.url), "utf8")
) as ProtocolFixture;

const POPUP_SOURCE = readFileSync(new URL("../src/popup-pages/PopupApp.tsx", import.meta.url), "utf8");
const BACKGROUND_SOURCE = readFileSync(new URL("../background.js", import.meta.url), "utf8");

afterEach(() => {
  vi.unstubAllGlobals();
});

describe("popup -> background message protocol", () => {
  it("matches the fixture request/response and ignores unknown message types", async () => {
    const bg = await loadBackground();
    await expect(bg.env.dispatchMessage(fixture.popupToBackground.pollNow.request)).resolves.toEqual(
      fixture.popupToBackground.pollNow.response
    );
    // JSON cannot encode `undefined`; the fixture uses null to mean "no sendResponse".
    expect(fixture.popupToBackground.unknownType.response).toBeNull();
    await expect(bg.env.dispatchMessage(fixture.popupToBackground.unknownType.request)).resolves.toBeUndefined();
  });

  it("keeps both sides pinned to the fixture message literal", () => {
    expect(fixture.popupToBackground.pollNow.request).toEqual({ type: "lanlu_poll_now" });
    expect(POPUP_SOURCE).toContain(`{ type: "lanlu_poll_now" }`);
    expect(BACKGROUND_SOURCE).toContain('message.type !== "lanlu_poll_now"');
  });
});

describe("queue storage protocol fixture", () => {
  it("reads the zustand persist shape used by the popup", async () => {
    const entries = fixture.storage.persistedQueue.state.entries;
    const bg = await loadBackground({
      local: { [fixture.storage.queueKey]: JSON.stringify(fixture.storage.persistedQueue) },
    });
    await expect(bg.api.readQueueEntries()).resolves.toEqual(entries);
  });

  it("round-trips a queue entry written by the popup zustand store into the background reader", async () => {
    const env = createFakeChrome();
    vi.stubGlobal("chrome", env.chrome);

    const { useDownloadQueueStore } = await import("~/store/download-queue");
    useDownloadQueueStore.getState().clearAll();
    useDownloadQueueStore.getState().add({
      url: "https://example.com/queue-roundtrip",
      title: "Roundtrip",
      tabId: 7,
      status: "queued",
      downloadTaskId: 55,
      downloadProgress: 0,
    });

    await waitFor(
      () =>
        typeof env.local[fixture.storage.queueKey] === "string" &&
        queueEntries(env.local[fixture.storage.queueKey] as string).length === 1,
      "popup zustand persist write"
    );
    const [written] = queueEntries(env.local[fixture.storage.queueKey] as string);
    expect(written).toMatchObject({
      url: "https://example.com/queue-roundtrip",
      title: "Roundtrip",
      tabId: 7,
      status: "queued",
      downloadTaskId: 55,
      downloadProgress: 0,
    });
    expect(typeof written.id).toBe("string");
    expect(typeof written.createdAt).toBe("number");
    expect(typeof written.updatedAt).toBe("number");

    const bg = await loadBackground({ local: env.local });
    const [read] = await bg.api.readQueueEntries();
    expect(read).toMatchObject({ id: written.id, url: written.url, status: "queued", downloadTaskId: 55 });
  });
});

describe("server SSE v2 payload fixtures", () => {
  for (const testCase of fixture.sse) {
    it(`${testCase.name} is applied to the queue`, async () => {
      const tabId = typeof testCase.entry.tabId === "number" ? testCase.entry.tabId : undefined;
      const bg = await loadBackground({
        local: {
          [fixture.storage.settingsKey]: {
            ...fixture.settings,
            autoCloseTabOnComplete: !!testCase.autoClose,
          },
          [fixture.storage.queueKey]: persistedQueue([testCase.entry]),
        },
        tabs:
          tabId == null
            ? []
            : [{ id: tabId, index: 0, active: true, url: String(testCase.entry.url) }],
        fetch: (url) => {
          if (url.endsWith("/api/admin/taskpool/" + String(testCase.detail.id) + "/stream")) {
            return sseResponse([]);
          }
          const match = url.match(/\/api\/admin\/taskpool\/(\d+)$/);
          if (match) {
            const id = Number(match[1]);
            if (id === testCase.detail.id) return jsonResponse(testCase.detail);
            return jsonResponse({ id, status: "running", progress: 0, message: "", result: "" });
          }
          throw new Error(`unexpected fetch: ${url}`);
        },
      });

      await bg.api.handleSseEvent(testCase.entry.id, testCase.kind, {
        event: "snapshot",
        data: JSON.stringify(testCase.streamEvent),
      });
      await bg.flush(20);

      const stored = queueEntries(bg.env.local[fixture.storage.queueKey] as string).find(
        (item) => item.id === testCase.entry.id
      );
      expect(stored, "queue entry after SSE event").toBeDefined();
      for (const [key, value] of Object.entries(testCase.expected)) {
        expect(stored![key], `${testCase.name}.${key}`).toEqual(value);
      }
      for (const key of testCase.expectedAbsent ?? []) {
        expect(stored, `${testCase.name}.${key} should be absent`).not.toHaveProperty(key);
      }
      if (testCase.autoClose && tabId != null) {
        expect(bg.env.removedTabs).toContain(tabId);
      } else {
        expect(bg.env.removedTabs).toHaveLength(0);
      }
    });
  }
});
