import { createSignal, createTrackedEffect, onSettled, untrack } from 'solid-js';

/**
 * Keeps an overlay mounted for a short exit animation after it closes.
 * Enter state is driven immediately by open(), exit state by exiting().
 */
export function usePresence(open: () => boolean, duration = 150) {
  const [mounted, setMounted] = createSignal(open());
  let timer: ReturnType<typeof setTimeout> | null = null;

  const clearTimer = () => {
    if (timer) {
      clearTimeout(timer);
      timer = null;
    }
  };

  createTrackedEffect(() => {
    const isOpen = open();
    clearTimer();
    if (isOpen) {
      setMounted(true);
      return;
    }
    if (!untrack(mounted)) return;
    timer = setTimeout(() => {
      timer = null;
      setMounted(false);
    }, duration);
  });

  onSettled(() => () => clearTimer());

  return {
    visible: () => open() || mounted(),
    exiting: () => !open() && mounted(),
  };
}
