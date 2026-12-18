import { onSettled } from 'solid-js';
import { useFullscreenMode } from '@/hooks/use-reader-settings';
import { logger } from '@/lib/utils/logger';

/**
 * Reader fullscreen controller: fullscreen API + best-effort orientation lock
 * on coarse pointers, kept in sync with document.fullscreenElement.
 */
export function useReaderFullscreen() {
  const [isFullscreen, setIsFullscreen] = useFullscreenMode();

  const unlockOrientation = () => {
    if (typeof window === 'undefined') return;
    try {
      const orientation: any = (window.screen as any)?.orientation;
      orientation?.unlock?.();
    } catch {
      // Ignore: orientation unlock is best-effort.
    }
  };

  const toggleFullscreen = async () => {
    if (!document.fullscreenElement) {
      try {
        // On some mobile browsers, entering fullscreen may auto-rotate to landscape.
        // If supported, lock the orientation to whatever the user currently has.
        const currentOrientation =
          typeof window !== 'undefined' ? window.screen?.orientation?.type : undefined;

        await document.documentElement.requestFullscreen();
        setIsFullscreen(true);
        if (typeof window !== 'undefined') {
          localStorage.setItem('reader-fullscreen-mode', 'true');
        }

        if (typeof window !== 'undefined') {
          // TS/lib.dom types vary; treat Screen Orientation API as optional/best-effort.
          const orientation: any = (window.screen as any)?.orientation;
          const canLock = typeof orientation?.lock === 'function';
          // Only try on touch/coarse-pointer devices to avoid noisy errors on desktop.
          const isCoarsePointer =
            typeof window.matchMedia === 'function' && window.matchMedia('(pointer: coarse)').matches;
          if (canLock && isCoarsePointer) {
            const lockTarget =
              currentOrientation?.startsWith('landscape') ? 'landscape' : 'portrait';
            try {
              await orientation.lock(lockTarget);
            } catch {
              // Ignore: orientation lock is best-effort and may be blocked by the browser/OS.
            }
          }
        }
      } catch (err) {
        logger.operationFailed('enter fullscreen', err);
      }
    } else {
      try {
        await document.exitFullscreen();
        setIsFullscreen(false);
        if (typeof window !== 'undefined') {
          localStorage.setItem('reader-fullscreen-mode', 'false');
        }
        unlockOrientation();
      } catch (err) {
        logger.operationFailed('exit fullscreen', err);
      }
    }
  };

  onSettled(() => {
    const handleFullscreenChange = () => {
      const active = !!document.fullscreenElement;
      setIsFullscreen(active);
      if (!active) unlockOrientation();
      if (typeof window !== 'undefined') {
        localStorage.setItem('reader-fullscreen-mode', active ? 'true' : 'false');
      }
    };

    handleFullscreenChange();
    document.addEventListener('fullscreenchange', handleFullscreenChange);
    return () => {
      document.removeEventListener('fullscreenchange', handleFullscreenChange);
    };
  });

  return { isFullscreen, toggleFullscreen } as const;
}
