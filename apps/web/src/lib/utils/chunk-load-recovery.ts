const CHUNK_RELOAD_STORAGE_KEY = 'lanlu:chunk-reload-at';
const CHUNK_RELOAD_COOLDOWN_MS = 10_000;

const CHUNK_ERROR_PATTERNS = [
  /Failed to fetch dynamically imported module/i,
  /error loading dynamically imported module/i,
  /Importing a module script failed/i,
  /Unable to preload CSS/i,
  /dynamically imported module/i,
];

let reloadScheduled = false;

export function isChunkLoadError(error: unknown): boolean {
  if (!error) return false;
  const name =
    typeof error === 'object' && 'name' in error
      ? String((error as { name: unknown }).name)
      : '';
  if (name === 'ChunkLoadError') return true;

  const message =
    error instanceof Error
      ? error.message
      : typeof error === 'string'
        ? error
        : '';
  if (!message) return false;
  return CHUNK_ERROR_PATTERNS.some((pattern) => pattern.test(message));
}

function readLastReloadAt(): number {
  try {
    const raw = window.sessionStorage.getItem(CHUNK_RELOAD_STORAGE_KEY);
    const parsed = raw ? Number.parseInt(raw, 10) : 0;
    return Number.isFinite(parsed) ? parsed : 0;
  } catch {
    return 0;
  }
}

function writeLastReloadAt(timestamp: number): void {
  try {
    window.sessionStorage.setItem(CHUNK_RELOAD_STORAGE_KEY, String(timestamp));
  } catch {
    // Storage can be unavailable (private mode / disabled); the in-memory
    // guard still prevents a reload loop within this page instance.
  }
}

export function recoverFromChunkLoadError(
  error: unknown,
  options: { now?: number; reload?: () => void } = {}
): boolean {
  if (!isChunkLoadError(error)) return false;
  if (reloadScheduled) return true;
  const now = options.now ?? Date.now();
  if (now - readLastReloadAt() < CHUNK_RELOAD_COOLDOWN_MS) return false;

  reloadScheduled = true;
  writeLastReloadAt(now);
  // Reloading fetches fresh HTML and the current asset manifest, replacing
  // stale lazy-route chunk URLs left behind by an older deployment.
  (options.reload ?? (() => window.location.reload()))();
  return true;
}

export async function loadChunkWithRecovery<T>(loader: () => Promise<T>): Promise<T> {
  try {
    return await loader();
  } catch (error) {
    if (recoverFromChunkLoadError(error)) {
      // Keep the caller pending while the page reloads instead of rejecting
      // into the reactive root, which would halt Solid's reactivity.
      return new Promise<T>(() => {});
    }
    throw error;
  }
}

export function installChunkLoadRecovery(): void {
  if (typeof window === 'undefined') return;

  window.addEventListener('vite:preloadError', (event) => {
    const payload = (event as Event & { payload?: unknown }).payload;
    recoverFromChunkLoadError(payload);
  });

  window.addEventListener('unhandledrejection', (event) => {
    if (recoverFromChunkLoadError(event.reason)) {
      event.preventDefault();
    }
  });
}
