import { toast as sonnerToast } from 'solid-sonner';
import type { ConfirmOptions } from '@/lib/ui/feedback-runtime';
import { getConfirmHandler } from '@/lib/ui/feedback-runtime';

export type ToastId = string | number;
export type ToastOptions = { id?: ToastId; [key: string]: unknown };
export type ToastPromiseMessages<T> = {
  loading: string;
  success: string | ((data: T) => string);
  error: string | ((error: unknown) => string);
};

let toastIdCounter = 0;

function nextToastId(): ToastId {
  toastIdCounter += 1;
  return 'lanlu-toast-' + toastIdCounter;
}

function withToastId(options: ToastOptions | undefined, toastId: ToastId): any {
  if (options?.id !== undefined) return options;
  return options ? { ...options, id: toastId } : { id: toastId };
}

function scheduleToastCall(
  method: 'success' | 'error' | 'info' | 'warning' | 'loading',
  message: string,
  options?: ToastOptions
): ToastId {
  const toastId = options?.id ?? nextToastId();
  (sonnerToast as any)[method](message, withToastId(options, toastId));
  return toastId;
}

export async function confirm(options: ConfirmOptions): Promise<boolean> {
  if (typeof window === 'undefined') return false;
  const handler = getConfirmHandler();
  if (handler) {
    try {
      return await handler(options);
    } catch {
      // ignore confirm handler errors and fall back to window.confirm
    }
  }
  const fallbackText = [options.title.trim(), options.description.trim()]
    .filter((part) => part.length > 0)
    .join('\n\n');
  return window.confirm(fallbackText);
}

export const toast = {
  success(message: string, options?: ToastOptions) {
    return scheduleToastCall('success', message, options);
  },
  error(message: string, options?: ToastOptions) {
    return scheduleToastCall('error', message, options);
  },
  info(message: string, options?: ToastOptions) {
    return scheduleToastCall('info', message, options);
  },
  warning(message: string, options?: ToastOptions) {
    return scheduleToastCall('warning', message, options);
  },
  loading(message: string, options?: ToastOptions) {
    return scheduleToastCall('loading', message, options);
  },
  dismiss(toastId?: ToastId) {
    sonnerToast.dismiss(toastId as any);
  },
  promise<T>(promise: Promise<T>, messages: ToastPromiseMessages<T>, options?: ToastOptions): ToastId {
    const toastId = options?.id ?? nextToastId();
    (sonnerToast as any).promise(promise, { ...messages, ...withToastId(options, toastId) });
    return toastId;
  },
};
