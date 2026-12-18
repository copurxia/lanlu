import { extractApiError } from '@/lib/utils/api-utils';

export type AuthSectionContext = {
  setError: (message: string | null) => void;
  setSuccess: (message: string | null) => void;
  requestStepUp: (purposeText?: string) => Promise<boolean>;
};

export function getAuthErrorMessage(error: unknown, fallback: string): string {
  return extractApiError(error, fallback);
}

export type AvatarPan = { x: number; y: number };

export type AvatarDrawGeometry = {
  dx: number;
  dy: number;
  dw: number;
  dh: number;
};

export function computeAvatarDrawGeometry(
  size: number,
  naturalWidth: number,
  naturalHeight: number,
  zoom: number,
  pan: AvatarPan
): AvatarDrawGeometry {
  const w = naturalWidth;
  const h = naturalHeight;
  const baseScale = Math.max(size / w, size / h);
  const scale = baseScale * zoom;
  const dw = w * scale;
  const dh = h * scale;

  let dx = (size - dw) / 2 + pan.x;
  let dy = (size - dh) / 2 + pan.y;

  const minDx = size - dw;
  const minDy = size - dh;
  dx = Math.min(0, Math.max(minDx, dx));
  dy = Math.min(0, Math.max(minDy, dy));
  return { dx, dy, dw, dh };
}
