/**
 * Loads the real `apps/extension/background.js` service worker into Node.
 *
 * The production file is a Plasmo MV3 entry with no imports/exports and
 * top-level `chrome.*` listener registration. Rather than refactor it (which
 * would change packaging and startup ordering), the test harness wraps it in a
 * `new Function` with fake `chrome`/`fetch`/timers and appends a read-only
 * epilogue exposing existing internal functions for assertions.
 *
 * If a function referenced by the epilogue is renamed, loading throws loudly
 * instead of silently skipping coverage.
 */

import { readFileSync } from "node:fs";

import { createFakeChrome, type FakeChromeEnv, type FakeChromeOptions } from "./fakes/chrome";
import { createFakeFetch, type FakeFetchHandler, type RecordedFetch } from "./fakes/fetch";

export type SseEvent = { event: string; data: string };
export type QueueEntry = {
  id: string;
  url: string;
  status: string;
  [key: string]: unknown;
};

export type BackgroundApi = {
  statusFromEntry(entry: unknown): string | null;
  statusFromCache(cache: unknown, url: string): string | null;
  pickLatestEntryByUrl(entries: unknown[], url: string): unknown;
  normalizeStatus(raw: unknown): string;
  clampProgress(value: unknown): number;
  latestLogLine(text: unknown): string;
  taskDisplayMessage(task: unknown, logTail: unknown, logDelta: unknown): string;
  getSourceSearchCandidates(input: string): string[];
  normalizeServerUrl(input: unknown): string;
  parseScanTaskIdFromDownloadResult(raw: unknown): number | null;
  parseCallbackTaskIdFromDownloadResult(raw: unknown): number | null;
  parseScanTaskIdFromCallbackResult(raw: unknown): number | null;
  parseArchiveIdFromScanResult(raw: unknown): string | null;
  isMissingTabErrorMessage(message: unknown): boolean;
  buildStreamKey(entryId: string, kind: string, taskId: number): string;
  readSseStream(
    body: ReadableStream<Uint8Array>,
    onEvent: (event: SseEvent) => void | Promise<void>
  ): Promise<void>;
  handleSseEvent(entryId: string, kind: "download" | "callback" | "scan", event: SseEvent): Promise<void>;
  readQueueEntries(): Promise<QueueEntry[]>;
  writeQueueEntry(entryId: string, patch: Record<string, unknown>): Promise<void>;
  readStatusCache(): Promise<Record<string, unknown>>;
  writeStatusCache(url: string, entry: Record<string, unknown>): Promise<void>;
  readSettingsRaw(): Promise<Record<string, unknown> | null>;
  getAuth(): Promise<{ serverUrl: string; token: string } | null>;
  getAuthConfigured(): Promise<boolean>;
  updateBadgeForActiveTab(): Promise<void>;
  updateBadgeForTab(tabId: number, tabUrl?: string): Promise<void>;
  maybeAutoCloseTabForEntry(entryId: string): Promise<void>;
  closeTabById(tabId: number): Promise<void>;
  createSseConnection(
    auth: { serverUrl: string; token: string },
    entryId: string,
    taskId: number,
    kind: "download" | "callback" | "scan"
  ): { close: () => void };
  syncSseSubscriptions(): Promise<void>;
  closeAllSseConnections(): void;
  sseState(): { connections: string[]; retries: string[] };
  autoCloseHandled(): string[];
};

export type LoadBackgroundOptions = FakeChromeOptions & {
  fetch?: FakeFetchHandler;
  debug?: boolean;
  timerClampMs?: number;
};

export type LoadedBackground = {
  api: BackgroundApi;
  env: FakeChromeEnv;
  fetchCalls: RecordedFetch[];
  flush: (rounds?: number) => Promise<void>;
};

const BACKGROUND_SOURCE = readFileSync(new URL("../background.js", import.meta.url), "utf8");

const EPILOGUE = `
;const __lanluBackgroundApi = {
  statusFromEntry,
  statusFromCache,
  pickLatestEntryByUrl,
  normalizeStatus,
  clampProgress,
  latestLogLine,
  taskDisplayMessage,
  getSourceSearchCandidates,
  normalizeServerUrl,
  parseScanTaskIdFromDownloadResult,
  parseCallbackTaskIdFromDownloadResult,
  parseScanTaskIdFromCallbackResult,
  parseArchiveIdFromScanResult,
  isMissingTabErrorMessage,
  buildStreamKey,
  readSseStream,
  handleSseEvent,
  readQueueEntries,
  writeQueueEntry,
  readStatusCache,
  writeStatusCache,
  readSettingsRaw,
  getAuth,
  getAuthConfigured,
  updateBadgeForActiveTab,
  updateBadgeForTab,
  maybeAutoCloseTabForEntry,
  closeTabById,
  createSseConnection,
  syncSseSubscriptions,
  closeAllSseConnections,
  sseState: () => ({
    connections: Array.from(sseConnections.keys()),
    retries: Array.from(sseRetryTimers.keys()),
  }),
  autoCloseHandled: () => Array.from(autoCloseHandledEntries),
};
globalThis.__lanluBackgroundApi = __lanluBackgroundApi;
`;

type BackgroundFactory = (
  chrome: Record<string, unknown>,
  fetchImpl: typeof fetch,
  setTimeoutImpl: (handler: (...args: unknown[]) => void, timeout?: number, ...args: unknown[]) => unknown,
  clearTimeoutImpl: typeof clearTimeout,
  consoleImpl: Pick<Console, "log" | "warn" | "error">
) => void;

export async function flush(rounds = 10): Promise<void> {
  for (let index = 0; index < rounds; index += 1) {
    await new Promise((resolve) => setTimeout(resolve, 0));
  }
}

export async function waitFor<T>(
  read: () => T | null | undefined | false,
  description: string,
  timeoutMs = 3000
): Promise<T> {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    const value = read();
    if (value) return value;
    if (Date.now() > deadline) throw new Error(`timed out waiting for ${description}`);
    await new Promise((resolve) => setTimeout(resolve, 2));
  }
}

export async function loadBackground(options: LoadBackgroundOptions = {}): Promise<LoadedBackground> {
  const env = createFakeChrome(options);
  const fakeFetch = createFakeFetch(
    options.fetch ??
      ((url) => {
        throw new Error(`unexpected fetch in test: ${url}`);
      })
  );
  const quietConsole: Pick<Console, "log" | "warn" | "error"> = {
    log: () => undefined,
    warn: () => undefined,
    error: () => undefined,
  };
  const consoleImpl = options.debug ? console : quietConsole;
  const clampMs = options.timerClampMs ?? 5;
  const setTimeoutImpl = (handler: (...args: unknown[]) => void, timeout?: number, ...args: unknown[]) =>
    setTimeout(handler, Math.min(Number(timeout) || 0, clampMs), ...args);

  const factory = new Function(
    "chrome",
    "fetch",
    "setTimeout",
    "clearTimeout",
    "console",
    `${BACKGROUND_SOURCE}\n${EPILOGUE}`
  ) as BackgroundFactory;
  factory(env.chrome, fakeFetch.fetch, setTimeoutImpl, clearTimeout, consoleImpl);

  const host = globalThis as Record<string, unknown>;
  const api = host.__lanluBackgroundApi as BackgroundApi;
  delete host.__lanluBackgroundApi;

  await flush();
  return { api, env, fetchCalls: fakeFetch.calls, flush };
}

export function persistedQueue(entries: QueueEntry[]): string {
  return JSON.stringify({ state: { entries }, version: 1 });
}

export function queueEntries(serialized: string | undefined): QueueEntry[] {
  if (!serialized) return [];
  const parsed = JSON.parse(serialized) as { state?: { entries?: QueueEntry[] } };
  return parsed.state?.entries ?? [];
}
