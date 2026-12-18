import { createSignal, onSettled } from 'solid-js';
import { toast, type ToastId } from '@/lib/ui/feedback';

export type ReaderJumpTarget = 'prevPage' | 'nextPage' | 'prevChapter' | 'nextChapter';
export type ReaderTranslate = (key: string, params?: Record<string, string | number>) => string;

const TARGET_KEYS: Record<ReaderJumpTarget, string> = {
  prevPage: 'reader.jumpPrevPage',
  nextPage: 'reader.jumpNextPage',
  prevChapter: 'reader.jumpPrevChapter',
  nextChapter: 'reader.jumpNextChapter',
};

export const DEFAULT_JUMP_COUNTDOWN_SECONDS = 3;

/**
 * Shared countdown toast used before page/chapter jumps triggered by wheel,
 * video end or webtoon edge. Keeps the toast text localized and cancels the
 * pending jump cleanly when the component unmounts.
 */
export function useJumpCountdown(t: ReaderTranslate, duration = DEFAULT_JUMP_COUNTDOWN_SECONDS) {
  const [active, setActive] = createSignal(false);
  const secondsRef = { current: duration };
  const timerRef: { current: ReturnType<typeof setInterval> | null } = { current: null };
  const toastIdRef: { current: ToastId | null } = { current: null };

  const cancel = () => {
    if (timerRef.current) {
      clearInterval(timerRef.current);
      timerRef.current = null;
    }
    if (toastIdRef.current !== null) {
      toast.dismiss(toastIdRef.current);
      toastIdRef.current = null;
    }
    secondsRef.current = duration;
    setActive(false);
  };

  onSettled(() => {
    return () => cancel();
  });

  const renderText = (target: ReaderJumpTarget, seconds: number) =>
    t('reader.jumpCountdown', {
      target: t(TARGET_KEYS[target]),
      seconds,
    });

  const showToast = (target: ReaderJumpTarget, seconds: number, id?: ToastId) => {
    const options: Record<string, unknown> = {
      duration: seconds * 1000,
      action: { label: t('common.cancel'), onClick: cancel },
    };
    if (id !== undefined) options.id = id;
    return toast.loading(renderText(target, seconds), options);
  };

  const start = (target: ReaderJumpTarget, onDone: () => void) => {
    if (timerRef.current) return;
    setActive(true);
    secondsRef.current = duration;
    toastIdRef.current = showToast(target, duration);

    timerRef.current = setInterval(() => {
      secondsRef.current -= 1;
      if (secondsRef.current <= 0) {
        cancel();
        onDone();
        return;
      }
      if (toastIdRef.current !== null) {
        toastIdRef.current = showToast(target, secondsRef.current, toastIdRef.current);
      }
    }, 1000);
  };

  return {
    get active() {
      return active();
    },
    start,
    cancel,
  } as const;
}
