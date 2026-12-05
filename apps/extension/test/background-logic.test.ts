import { beforeAll, describe, expect, it } from "vitest";

import { loadBackground, type BackgroundApi } from "./background-harness";
import { streamFromChunks, type SseFrame } from "./fakes/fetch";

let api: BackgroundApi;

beforeAll(async () => {
  ({ api } = await loadBackground());
});

describe("background status mapping", () => {
  it("maps queue entry status to badge status", () => {
    const cases: Array<[unknown, string | null]> = [
      [{ status: "queued" }, "downloading"],
      [{ status: "running" }, "downloading"],
      [{ status: "waiting" }, "downloading"],
      [{ status: "completed" }, "done"],
      [{ status: "exists" }, "done"],
      [{ status: "failed" }, "error"],
      [{ status: "stopped" }, "error"],
      [{ status: "unknown" }, null],
      [{}, null],
      [null, null],
      ["running", null],
    ];
    for (const [entry, expected] of cases) {
      expect(api.statusFromEntry(entry), JSON.stringify(entry)).toBe(expected);
    }
  });

  it("maps tab status cache to badge status", () => {
    const cache = {
      "https://a.test/saved": { status: "saved" },
      "https://a.test/missing": { status: "not_saved" },
      "https://a.test/error": { status: "error" },
      "https://a.test/unknown": { status: "other" },
      "https://a.test/broken": "nope",
    };
    expect(api.statusFromCache(cache, "https://a.test/saved")).toBe("done");
    expect(api.statusFromCache(cache, "https://a.test/missing")).toBe("not_found");
    expect(api.statusFromCache(cache, "https://a.test/error")).toBe("error");
    expect(api.statusFromCache(cache, "https://a.test/unknown")).toBeNull();
    expect(api.statusFromCache(cache, "https://a.test/broken")).toBeNull();
    expect(api.statusFromCache(cache, "https://a.test/absent")).toBeNull();
    expect(api.statusFromCache(null, "https://a.test/saved")).toBeNull();
  });

  it("normalizes task status, defaulting unknown values to running", () => {
    expect(api.normalizeStatus("pending")).toBe("queued");
    expect(api.normalizeStatus("running")).toBe("running");
    expect(api.normalizeStatus("waiting")).toBe("waiting");
    expect(api.normalizeStatus("completed")).toBe("completed");
    expect(api.normalizeStatus("failed")).toBe("failed");
    expect(api.normalizeStatus("stopped")).toBe("stopped");
    expect(api.normalizeStatus("weird")).toBe("running");
    expect(api.normalizeStatus(null)).toBe("running");
  });

  it("clamps progress to 0..100 and defaults non-numbers to 0", () => {
    expect(api.clampProgress(0)).toBe(0);
    expect(api.clampProgress(42.5)).toBe(42.5);
    expect(api.clampProgress(100)).toBe(100);
    expect(api.clampProgress(-5)).toBe(0);
    expect(api.clampProgress(101)).toBe(100);
    expect(api.clampProgress("42")).toBe(0);
    expect(api.clampProgress(null)).toBe(0);
    expect(api.clampProgress(undefined)).toBe(0);
  });
});

describe("background log message helpers", () => {
  it("uses the last non-empty, non-fetching log line and truncates at 120 chars", () => {
    expect(api.latestLogLine("")).toBe("");
    expect(api.latestLogLine(null)).toBe("");
    expect(api.latestLogLine("fetching url\nlast line")).toBe("last line");
    expect(api.latestLogLine("  Fetching chunk  \n\n  done  ")).toBe("done");
    expect(api.latestLogLine("a".repeat(130))).toBe(`${"a".repeat(120)}...`);
    expect(api.latestLogLine("short")).toBe("short");
  });

  it("prefers task message, then log tail, then log delta", () => {
    expect(api.taskDisplayMessage({ message: "from task" }, "tail", "delta")).toBe("from task");
    expect(api.taskDisplayMessage({ message: "" }, "tail", "delta")).toBe("tail");
    expect(api.taskDisplayMessage({}, "", "delta")).toBe("delta");
    expect(api.taskDisplayMessage({}, "", "")).toBe("");
    expect(api.taskDisplayMessage(null, null, null)).toBe("");
  });
});

describe("background task result parsers", () => {
  it("parses scan task id from download result (task_id)", () => {
    expect(api.parseScanTaskIdFromDownloadResult('{"task_id":7}')).toBe(7);
    expect(api.parseScanTaskIdFromDownloadResult('{"task_id":" 8 "}')).toBe(8);
    expect(api.parseScanTaskIdFromDownloadResult('{"task_id":"x"}')).toBeNull();
    expect(api.parseScanTaskIdFromDownloadResult('{"task_id":null}')).toBeNull();
    expect(api.parseScanTaskIdFromDownloadResult("not json")).toBeNull();
    expect(api.parseScanTaskIdFromDownloadResult("")).toBeNull();
    expect(api.parseScanTaskIdFromDownloadResult(null)).toBeNull();
  });

  it("parses callback task id from download result (callback_task_id)", () => {
    expect(api.parseCallbackTaskIdFromDownloadResult('{"callback_task_id":9}')).toBe(9);
    expect(api.parseCallbackTaskIdFromDownloadResult('{"callback_task_id":" 10 "}')).toBe(10);
    expect(api.parseCallbackTaskIdFromDownloadResult('{"callback_task_id":""}')).toBeNull();
    expect(api.parseCallbackTaskIdFromDownloadResult("{}")).toBeNull();
    expect(api.parseCallbackTaskIdFromDownloadResult("[]")).toBeNull();
    expect(api.parseCallbackTaskIdFromDownloadResult(undefined)).toBeNull();
  });

  it("parses scan task id from callback result (scan_task_id)", () => {
    expect(api.parseScanTaskIdFromCallbackResult('{"scan_task_id":11}')).toBe(11);
    expect(api.parseScanTaskIdFromCallbackResult('{"scan_task_id":"12"}')).toBe(12);
    expect(api.parseScanTaskIdFromCallbackResult('{"scan_task_id":"oops"}')).toBeNull();
    expect(api.parseScanTaskIdFromCallbackResult("{")).toBeNull();
  });

  it("parses archive id from scan result (archive_id)", () => {
    expect(api.parseArchiveIdFromScanResult('{"archive_id":"arc-1"}')).toBe("arc-1");
    expect(api.parseArchiveIdFromScanResult('{"archive_id":" arc-2 "}')).toBe(" arc-2 ");
    expect(api.parseArchiveIdFromScanResult('{"archive_id":"   "}')).toBeNull();
    expect(api.parseArchiveIdFromScanResult('{"archive_id":42}')).toBeNull();
    expect(api.parseArchiveIdFromScanResult("nope")).toBeNull();
  });
});

describe("background URL helpers", () => {
  it("normalizes server URLs", () => {
    expect(api.normalizeServerUrl(" http://lanlu.test/ ")).toBe("http://lanlu.test");
    expect(api.normalizeServerUrl("http://lanlu.test")).toBe("http://lanlu.test");
    expect(api.normalizeServerUrl("   ")).toBe("");
    expect(api.normalizeServerUrl(null)).toBe("");
    expect(api.normalizeServerUrl(42)).toBe("");
  });

  it("builds source search candidates with and without protocol", () => {
    expect(api.getSourceSearchCandidates("https://example.com/watch/1?x=1")).toEqual([
      "https://example.com/watch/1?x=1",
      "example.com/watch/1?x=1",
    ]);
    expect(api.getSourceSearchCandidates("https://example.com/a/")).toEqual([
      "https://example.com/a/",
      "https://example.com/a",
      "example.com/a/",
      "example.com/a",
    ]);
    expect(api.getSourceSearchCandidates("not a url")).toEqual([]);
  });

  it("selects the latest queue entry for a URL and skips malformed rows", () => {
    const entries = [
      { id: "old", url: "https://a.test/x", updatedAt: 10 },
      null,
      { id: "no-url", updatedAt: 99 },
      { id: "new", url: "https://a.test/x", updatedAt: 20, createdAt: 1 },
      { id: "other", url: "https://a.test/y", updatedAt: 30 },
      { id: "newest", url: "https://a.test/x", createdAt: 40 },
    ];
    expect(api.pickLatestEntryByUrl(entries, "https://a.test/x")).toMatchObject({ id: "newest" });
    expect(api.pickLatestEntryByUrl(entries, "https://a.test/missing")).toBeNull();
    expect(api.pickLatestEntryByUrl([], "https://a.test/x")).toBeNull();
  });

  it("builds a stable SSE stream key", () => {
    expect(api.buildStreamKey("entry-1", "download", 42)).toBe("entry-1:download:42");
  });

  it("recognizes missing-tab errors", () => {
    expect(api.isMissingTabErrorMessage("No tab with id: 5.")).toBe(true);
    expect(api.isMissingTabErrorMessage("Tabs cannot be edited right now")).toBe(true);
    expect(api.isMissingTabErrorMessage("some other error")).toBe(false);
    expect(api.isMissingTabErrorMessage(null)).toBe(false);
  });
});

describe("background SSE framing", () => {
  async function readEvents(chunks: string[]): Promise<SseFrame[]> {
    const events: SseFrame[] = [];
    await api.readSseStream(streamFromChunks(chunks), (event) => {
      events.push(event);
    });
    return events;
  }

  it("parses events split across chunks, CRLF, comments and multi-line data", async () => {
    const events = await readEvents([
      'event: snapshot\ndata: {"a":1}\n',
      "\n",
      ": keep-alive\r\nevent: task\r\ndata: line1\r\ndata: line2\r\n\r\n",
      "event: done\ndata: tail",
    ]);
    expect(events).toEqual([
      { event: "snapshot", data: '{"a":1}' },
      { event: "task", data: "line1\nline2" },
      { event: "done", data: "tail" },
    ]);
  });

  it("ignores frames without data and defaults the event name to message", async () => {
    const events = await readEvents([
      "event: ping\n\n",
      "data: no-event-name\n\n",
      "data: value:with:colons\n\n",
    ]);
    expect(events).toEqual([
      { event: "message", data: "no-event-name" },
      { event: "message", data: "value:with:colons" },
    ]);
  });

  it("awaits async event handlers before continuing", async () => {
    const order: string[] = [];
    await api.readSseStream(streamFromChunks(["event: task\ndata: 1\n\nevent: task\ndata: 2\n\n"]), async (event) => {
      await new Promise((resolve) => setTimeout(resolve, 1));
      order.push(event.data);
    });
    expect(order).toEqual(["1", "2"]);
  });
});
