export type UploadTargetType =
  | 'archive'
  | 'tag_icon'
  | 'tag_background'
  | 'user_avatar'
  | 'metadata_asset'
  | 'plugin';

export interface ValidationResult {
  valid: boolean;
  error?: string;
}

export const CHUNK_SIZE = 10 * 1024 * 1024;
export const MAX_RETRIES = 3;
export const MAX_RETRIES_5XX = 5;
export const UPLOAD_IDLE_TIMEOUT = 600000;
export const SUPPORTED_EXTENSIONS = [
  'zip',
  'rar',
  '7z',
  'tar',
  'gz',
  'pdf',
  'epub',
  'mobi',
  'cbz',
  'cbr',
  'cb7',
  'cbt',
];
export const VOLUME_EXTENSIONS = [
  'zip.part.001',
  'zip.part.01',
  'zip.part.1',
  '7z.001',
  '7z.01',
  '7z.1',
  'tar.001',
  'tar.01',
  'tar.1',
  'tar.gz.001',
  'tar.gz.01',
  'tar.gz.1',
  'tgz.001',
  'tgz.01',
  'tgz.1',
  'z01',
  'z02',
  'part1.rar',
  'part01.rar',
  'part.1.rar',
  'r00',
];

export function validateUploadFile(
  file: { name: string; size: number },
  targetType: UploadTargetType = 'archive'
): ValidationResult {
  if (file.size <= 0) {
    return { valid: false, error: '文件不能为空' };
  }

  if (targetType && targetType !== 'archive') {
    return { valid: true };
  }

  const fullName = file.name.toLowerCase();
  const extension = fullName.split('.').pop()?.toLowerCase();
  if (!extension) {
    return { valid: false, error: '无法识别文件格式' };
  }

  if (SUPPORTED_EXTENSIONS.includes(extension)) {
    return { valid: true };
  }

  for (const volExt of VOLUME_EXTENSIONS) {
    if (fullName.endsWith(volExt)) {
      return { valid: true };
    }
  }

  if (/\.(?:\d{2,3}|z\d{2}|r\d{2})$/.test(fullName)) {
    return { valid: true };
  }

  return {
    valid: false,
    error: `不支持的文件格式: ${extension}。支持的格式: ${SUPPORTED_EXTENSIONS.join(', ')}`,
  };
}

export function getRemainingChunks(totalChunks: number, completedChunks: number[]): number[] {
  const remaining: number[] = [];
  for (let i = 0; i < totalChunks; i++) {
    if (!completedChunks.includes(i)) {
      remaining.push(i);
    }
  }
  return remaining;
}

export function getChunkRange(
  chunkIndex: number,
  totalBytes: number,
  chunkSize: number = CHUNK_SIZE
): { start: number; end: number; length: number } {
  const start = chunkIndex * chunkSize;
  const end = Math.min(start + chunkSize, totalBytes);
  return { start, end, length: Math.max(0, end - start) };
}

export function computeUploadedBytes(
  chunkIndices: number[],
  totalBytes: number,
  chunkSize: number = CHUNK_SIZE
): number {
  const unique = Array.from(new Set(chunkIndices)).sort((a, b) => a - b);
  return unique.reduce((total, idx) => total + getChunkRange(idx, totalBytes, chunkSize).length, 0);
}

export function computeUploadProgress(
  chunkIndices: number[],
  totalBytes: number,
  chunkSize: number = CHUNK_SIZE
): number {
  if (totalBytes <= 0) return 0;
  const uploaded = computeUploadedBytes(chunkIndices, totalBytes, chunkSize);
  return Math.round((uploaded / totalBytes) * 100);
}

export function clampTaskProgress(current: number, next: number): number {
  const normalized = Math.min(100, Math.max(0, next));
  return Math.max(current, normalized);
}

export type RetryableErrorInfo = {
  retryable: boolean;
  isPending409: boolean;
  is5xx: boolean;
};

export function getErrorStatusAndMessage(error: unknown): { status: number; message: string } {
  const candidate = error as {
    response?: { status?: unknown; data?: { message?: unknown } };
    message?: unknown;
  } | null;
  const status = Number(candidate?.response?.status ?? 0);
  const message = String(candidate?.response?.data?.message ?? candidate?.message ?? '');
  return { status, message };
}

export function classifyUploadRetryError(error: unknown): RetryableErrorInfo {
  const { status, message } = getErrorStatusAndMessage(error);

  if (status === 400 || status === 401 || status === 403 || status === 404 || status === 413 || status === 415) {
    return { retryable: false, isPending409: false, is5xx: false };
  }
  if (status === 409 && message.includes('文件已存在')) {
    return { retryable: false, isPending409: false, is5xx: false };
  }

  if (status === 409) {
    const isRecoverable409 =
      message.includes('任务正在排队') ||
      message.includes('任务状态异常: pending') ||
      message.includes('Out of order chunk') ||
      message.includes('Upload offset mismatch');
    return { retryable: isRecoverable409, isPending409: isRecoverable409, is5xx: false };
  }

  if (status >= 500) {
    return { retryable: true, isPending409: false, is5xx: true };
  }

  return { retryable: true, isPending409: false, is5xx: false };
}

export function computeRetryDelayMs(retryCount: number, isPending409: boolean): number {
  if (isPending409) return 5000;
  return Math.min(1000 * Math.pow(2, retryCount), 16000);
}

export function isTerminalUploadStatus(status: string | undefined): boolean {
  return status === 'completed' || status === 'failed' || status === 'stopped';
}

export function isUploadAbortError(error: unknown): boolean {
  if (!error || typeof error !== 'object') return false;
  const candidate = error as { name?: unknown; code?: unknown };
  return candidate.name === 'AbortError' || candidate.code === 'ERR_CANCELED';
}

export function parseUploadTaskResult(raw: unknown): Record<string, any> | null {
  if (typeof raw !== 'string' || raw.trim() === '') return null;
  try {
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) return null;
    return parsed as Record<string, any>;
  } catch {
    return null;
  }
}

export function buildChunkQueryParams(
  taskId: string,
  chunkIndex: number,
  totalChunks: number,
  filename: string = 'chunk.bin'
): URLSearchParams {
  const params = new URLSearchParams();
  params.append('taskId', taskId);
  params.append('chunkIndex', chunkIndex.toString());
  params.append('totalChunks', totalChunks.toString());
  params.append('filename', filename);
  return params;
}

export function bytesToHex(buffer: ArrayBuffer): string {
  return Array.from(new Uint8Array(buffer))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

export type UploadSessionLike = {
  completedChunks?: number[];
  status?: string;
  createdAt?: string;
  totalChunks?: number;
  [key: string]: unknown;
};

export function withCompletedChunk<T extends UploadSessionLike>(
  session: T,
  chunkIndex: number,
  totalChunks: number
): T & { completedChunks: number[]; status: string } {
  const completed = Array.isArray(session.completedChunks)
    ? [...(session.completedChunks as number[])]
    : [];
  if (!completed.includes(chunkIndex)) {
    completed.push(chunkIndex);
    completed.sort((a: number, b: number) => a - b);
  }
  return {
    ...session,
    completedChunks: completed,
    status: completed.length === totalChunks ? 'completed' : 'uploading',
  } as T & { completedChunks: number[]; status: string };
}

export function shouldRemoveUploadSession(
  session: UploadSessionLike,
  now: number,
  maxAge: number
): boolean {
  if (session.status === 'completed') return true;
  const createdAt = new Date(session.createdAt || '').getTime();
  if (!Number.isFinite(createdAt)) return true;
  return now - createdAt > maxAge;
}

export function getUploadErrorMessage(error: any): string {
  if (error.response?.status === 413) {
    return '文件太大，请选择较小的文件';
  } else if (error.response?.status === 415) {
    return '不支持的文件格式';
  } else if (error.code === 'NETWORK_ERROR') {
    return '网络连接失败，请检查网络后重试';
  } else if (error.response?.status === 408) {
    return '上传超时，请检查网络连接或尝试较小的文件';
  } else {
    return error.message || '上传失败，请稍后重试';
  }
}
