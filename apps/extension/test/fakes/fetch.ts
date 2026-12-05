/**
 * Fetch/SSE fakes for extension background tests.
 *
 * `createFakeFetch` records every request and rejects unexpected URLs, so a test
 * can never silently reach the real network. Responses are built with Node's
 * global `Response` so `resp.ok/status/text()/body.getReader()` behave like the
 * fetch implementation used by the extension.
 */

export type RecordedFetch = {
  url: string;
  init: RequestInit & { headers?: Record<string, string> };
};

export type FakeFetchHandler = (
  url: string,
  init: RecordedFetch["init"],
  calls: RecordedFetch[]
) => Response | Promise<Response>;

function requestUrl(input: string | URL | Request): string {
  if (typeof input === "string") return input;
  if (input instanceof URL) return input.toString();
  return input.url;
}

export function createFakeFetch(handler: FakeFetchHandler): {
  fetch: typeof fetch;
  calls: RecordedFetch[];
} {
  const calls: RecordedFetch[] = [];
  const fakeFetch = async (input: string | URL | Request, init?: RequestInit): Promise<Response> => {
    const recorded: RecordedFetch = {
      url: requestUrl(input),
      init: { ...(init ?? {}) } as RecordedFetch["init"],
    };
    calls.push(recorded);
    return handler(recorded.url, recorded.init, calls);
  };
  return { fetch: fakeFetch as typeof fetch, calls };
}

export function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json" },
  });
}

export type SseFrame = { event: string; data: string };

export function formatSse(events: SseFrame[]): string {
  return events.map((event) => `event: ${event.event}\ndata: ${event.data}\n\n`).join("");
}

export function sseResponse(events: SseFrame[] | string): Response {
  const body = typeof events === "string" ? events : formatSse(events);
  return new Response(body, {
    status: 200,
    headers: { "content-type": "text/event-stream" },
  });
}

export function streamFromChunks(chunks: string[]): ReadableStream<Uint8Array> {
  const encoder = new TextEncoder();
  return new ReadableStream<Uint8Array>({
    start(controller) {
      for (const chunk of chunks) controller.enqueue(encoder.encode(chunk));
      controller.close();
    },
  });
}

export function authHeader(init: RequestInit & { headers?: Record<string, string> }): string | undefined {
  const headers = init.headers ?? {};
  return headers.Authorization ?? headers.authorization;
}
