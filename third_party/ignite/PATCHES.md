# Ignite vendored patches

Upstream: https://gitcode.com/copur/ignite-cangjie.git branch `stdx`
Base commit: `887723da036ab3676f5789e167f077ae47bb4e8e` (version 0.6.41)

Vendored under `third_party/ignite` so server builds are reproducible offline and
fixes can land without waiting for an upstream branch.

## Patches

1. `src/ctx.cj` — `Ctx.bodyBytes()`
   - Previous implementation appended body bytes one by one into `ArrayList<UInt8>`
     with a 4 KiB read buffer (quadratic overhead + tiny read chunks).
   - Now reads 64 KiB chunks via `ArrayList.add(all: slice)`, and `requestBody()`
     can replay a body cached by middleware (`setRequestBodyBytes`).
   - `streamRequestBodyToFile()` no longer allocates a byte array and copies byte
     by byte for every read; it writes the read slice directly.

2. `src/middleware/body_limit.cj` — `bodyLimitMiddleware`
   - Previous implementation trusted `Content-Length` only and parsed a missing
     header as 0, so `Transfer-Encoding: chunked` / length-less requests bypassed
     the limit.
   - Requests with a valid `Content-Length` keep streaming; requests without one
     are read with a hard cap and rejected with 413 as soon as the cap is crossed.
     Accepted bodies are cached for downstream handlers.
   - src/app.cj additionally enforces Config.bodyLimit in handleRequest (the
     configured middleware is not installed by all apps): declared Content-Length
     over the limit is rejected immediately, and requests without a usable length
     (chunked / HTTP/2) are read once up to the limit, cached via
     setRequestBodyBytes, or rejected with 413 + connection: close as soon as the
     cap is crossed. Requests with a valid in-range Content-Length still stream
     without buffering.

3. src/server_engine.cj — `readFileStringForEngine()`
   - Replaced per-byte `ArrayList.add` loop with 64 KiB chunk reads and proper
     `try/finally` file close.

## Client-side impact

- `BodyLimitMiddleware` now buffers only requests with no usable Content-Length.
- `Ctx.bodyBytes()` remains semantically identical (same bytes, same caching);
  `requestBody()` still returns a fresh stream over the same raw body for normal
  requests.
