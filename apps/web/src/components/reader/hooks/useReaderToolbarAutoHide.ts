import { createSignal, createTrackedEffect } from 'solid-js';

type MaybeAccessor<T> = T | (() => T);

function readValue<T>(value: MaybeAccessor<T>): T {
  return typeof value === 'function' ? (value as () => T)() : value;
}

export function useReaderToolbarAutoHide({
  autoHideEnabled,
  delayMs = 3000,
  edgeThreshold = 80,
}: {
  autoHideEnabled: MaybeAccessor<boolean>;
  delayMs?: MaybeAccessor<number>;
  edgeThreshold?: MaybeAccessor<number>;
}) {
  const [showToolbar, setShowToolbar] = createSignal(true);
  const autoHideTimeoutRef: { current: ReturnType<typeof setTimeout> | null } = { current: null };
  const mouseMoveHandlerRef: { current: ((e: MouseEvent) => void) | null } = { current: null };

  const clearAutoHideTimers = () => {
    if (autoHideTimeoutRef.current) {
      clearTimeout(autoHideTimeoutRef.current);
      autoHideTimeoutRef.current = null;
    }
  };

  const scheduleAutoHide = () => {
    if (!readValue(autoHideEnabled)) return;
    if (autoHideTimeoutRef.current) {
      clearTimeout(autoHideTimeoutRef.current);
    }
    autoHideTimeoutRef.current = setTimeout(() => {
      setShowToolbar(false);
    }, readValue(delayMs));
  };

  const hideToolbar = () => {
    setShowToolbar(false);
    clearAutoHideTimers();
  };

  const showToolbarAndSchedule = () => {
    if (!readValue(autoHideEnabled)) return;
    setShowToolbar(true);
    scheduleAutoHide();
  };

  const toggleToolbar = () => {
    if (!readValue(autoHideEnabled)) return;
    const next = !showToolbar();
    setShowToolbar(next);
    if (next) {
      scheduleAutoHide();
    } else {
      clearAutoHideTimers();
    }
  };

  createTrackedEffect(() => {
    const enabled = readValue(autoHideEnabled);
    const visible = showToolbar();
    clearAutoHideTimers();

    if (!enabled) {
      setShowToolbar(true);
      return;
    }

    if (visible) {
      scheduleAutoHide();
    }

    return () => {
      clearAutoHideTimers();
    };
  });

  // 鼠标靠近底部边缘时自动显示工具栏
  createTrackedEffect(() => {
    const enabled = readValue(autoHideEnabled);
    const edge = readValue(edgeThreshold);
    if (!enabled || typeof window === 'undefined') return;

    const handleMouseMove = (e: MouseEvent) => {
      const windowHeight = window.innerHeight;
      const mouseY = e.clientY;

      // 当鼠标靠近底部边缘时显示工具栏
      if (mouseY >= windowHeight - edge) {
        if (!showToolbar()) {
          showToolbarAndSchedule();
        }
      }
    };

    mouseMoveHandlerRef.current = handleMouseMove;
    document.addEventListener('mousemove', handleMouseMove);

    return () => {
      if (mouseMoveHandlerRef.current) {
        document.removeEventListener('mousemove', mouseMoveHandlerRef.current);
      }
    };
  });

  return {
    get showToolbar() {
      return showToolbar();
    },
    setShowToolbar,
    hideToolbar,
    toggleToolbar,
  } as const;
}
