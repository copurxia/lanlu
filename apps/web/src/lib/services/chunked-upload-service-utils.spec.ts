import { describe, expect, it } from 'vitest';
import {
  bytesToHex,
  buildChunkQueryParams,
  clampTaskProgress,
  classifyUploadRetryError,
  computeRetryDelayMs,
  computeUploadProgress,
  computeUploadedBytes,
  getChunkRange,
  getRemainingChunks,
  getUploadErrorMessage,
  isTerminalUploadStatus,
  isUploadAbortError,
  parseUploadTaskResult,
  shouldRemoveUploadSession,
  validateUploadFile,
  withCompletedChunk,
} from './chunked-upload-service-utils';

describe('validateUploadFile', () => {
  it('rejects empty files', () => {
    expect(validateUploadFile({ name: 'a.zip', size: 0 })).toEqual({
      valid: false,
      error: '文件不能为空',
    });
  });

  it('allows supported and volume extensions for archives', () => {
    expect(validateUploadFile({ name: 'book.CBZ', size: 1 }).valid).toBe(true);
    expect(validateUploadFile({ name: 'bundle.zip.part.001', size: 1 }).valid).toBe(true);
    expect(validateUploadFile({ name: 'archive.7z.002', size: 1 }).valid).toBe(true);
    expect(validateUploadFile({ name: 'file.z01', size: 1 }).valid).toBe(true);
    expect(validateUploadFile({ name: 'noext', size: 1 }).valid).toBe(false);
  });

  it('rejects unsupported extensions', () => {
    const result = validateUploadFile({ name: 'file.exe', size: 1 });
    expect(result.valid).toBe(false);
    expect(result.error).toContain('exe');
  });

  it('skips extension checks for non-archive targets', () => {
    expect(validateUploadFile({ name: 'face.exe', size: 10 }, 'user_avatar').valid).toBe(true);
  });
});

describe('chunk helpers', () => {
  it('computes remaining chunks', () => {
    expect(getRemainingChunks(4, [1, 3])).toEqual([0, 2]);
    expect(getRemainingChunks(3, [0, 1, 2])).toEqual([]);
  });

  it('computes ranges and uploaded bytes', () => {
    expect(getChunkRange(1, 25, 10)).toEqual({ start: 10, end: 20, length: 10 });
    expect(getChunkRange(2, 25, 10)).toEqual({ start: 20, end: 25, length: 5 });
    expect(getChunkRange(3, 25, 10)).toEqual({ start: 30, end: 25, length: 0 });
    expect(computeUploadedBytes([0, 0, 2], 25, 10)).toBe(15);
    expect(computeUploadProgress([0], 25, 10)).toBe(40);
    expect(computeUploadProgress([], 0, 10)).toBe(0);
  });

  it('clamps flowing task progress', () => {
    expect(clampTaskProgress(20, 60)).toBe(60);
    expect(clampTaskProgress(80, 60)).toBe(80);
    expect(clampTaskProgress(0, 150)).toBe(100);
    expect(clampTaskProgress(0, -10)).toBe(0);
  });
});

describe('retry classification', () => {
  it('classifies non-retryable client errors', () => {
    for (const status of [400, 401, 403, 404, 413, 415]) {
      expect(classifyUploadRetryError({ response: { status } })).toEqual({
        retryable: false,
        isPending409: false,
        is5xx: false,
      });
    }
    expect(
      classifyUploadRetryError({ response: { status: 409, data: { message: '文件已存在' } } })
    ).toEqual({ retryable: false, isPending409: false, is5xx: false });
  });

  it('classifies recoverable 409 and 5xx errors', () => {
    expect(
      classifyUploadRetryError({ response: { status: 409, data: { message: 'Out of order chunk' } } })
    ).toEqual({ retryable: true, isPending409: true, is5xx: false });
    expect(
      classifyUploadRetryError({ response: { status: 409, data: { message: 'unexpected' } } })
    ).toEqual({ retryable: false, isPending409: false, is5xx: false });
    expect(classifyUploadRetryError({ response: { status: 503 } })).toEqual({
      retryable: true,
      isPending409: false,
      is5xx: true,
    });
    expect(classifyUploadRetryError(new Error('network'))).toEqual({
      retryable: true,
      isPending409: false,
      is5xx: false,
    });
  });

  it('computes backoff delays', () => {
    expect(computeRetryDelayMs(0, false)).toBe(1000);
    expect(computeRetryDelayMs(2, false)).toBe(4000);
    expect(computeRetryDelayMs(6, false)).toBe(16000);
    expect(computeRetryDelayMs(0, true)).toBe(5000);
  });
});

describe('status and result helpers', () => {
  it('detects terminal and abort states', () => {
    expect(isTerminalUploadStatus('completed')).toBe(true);
    expect(isTerminalUploadStatus('running')).toBe(false);
    expect(isTerminalUploadStatus(undefined)).toBe(false);
    expect(isUploadAbortError({ name: 'AbortError' })).toBe(true);
    expect(isUploadAbortError({ code: 'ERR_CANCELED' })).toBe(true);
    expect(isUploadAbortError(new Error('x'))).toBe(false);
    expect(isUploadAbortError(null)).toBe(false);
  });

  it('parses task results safely', () => {
    expect(parseUploadTaskResult('{"process_task_id":7}')).toEqual({ process_task_id: 7 });
    expect(parseUploadTaskResult('[]')).toBeNull();
    expect(parseUploadTaskResult('')).toBeNull();
    expect(parseUploadTaskResult('{')).toBeNull();
  });

  it('builds chunk query params and hex digests', () => {
    expect(buildChunkQueryParams('t1', 2, 5).toString()).toBe(
      'taskId=t1&chunkIndex=2&totalChunks=5&filename=chunk.bin'
    );
    expect(bytesToHex(new Uint8Array([0, 15, 255]).buffer)).toBe('000fff');
  });
});

describe('upload session helpers', () => {
  it('appends completed chunks in order and updates status', () => {
    const first = withCompletedChunk({ completedChunks: [2] }, 0, 2);
    expect(first.completedChunks).toEqual([0, 2]);
    expect(first.status).toBe('completed');
    const duplicate = withCompletedChunk({ completedChunks: [1] }, 1, 3);
    expect(duplicate.completedChunks).toEqual([1]);
    expect(duplicate.status).toBe('uploading');
  });

  it('decides expired or completed sessions for cleanup', () => {
    const now = Date.parse('2024-01-02T00:00:00Z');
    expect(shouldRemoveUploadSession({ status: 'completed', createdAt: '2024-01-01T23:59:00Z' }, now, 60_000)).toBe(true);
    expect(shouldRemoveUploadSession({ status: 'uploading', createdAt: '2024-01-01T23:00:00Z' }, now, 60_000)).toBe(true);
    expect(shouldRemoveUploadSession({ status: 'uploading', createdAt: '2024-01-01T23:59:30Z' }, now, 60_000)).toBe(false);
    expect(shouldRemoveUploadSession({ status: 'uploading', createdAt: 'bad' }, now, 60_000)).toBe(true);
  });

  it('maps upload errors to messages', () => {
    expect(getUploadErrorMessage({ response: { status: 413 } })).toContain('文件太大');
    expect(getUploadErrorMessage({ response: { status: 415 } })).toContain('不支持的文件格式');
    expect(getUploadErrorMessage({ code: 'NETWORK_ERROR' })).toContain('网络连接失败');
    expect(getUploadErrorMessage({ response: { status: 408 } })).toContain('上传超时');
    expect(getUploadErrorMessage({ message: 'boom' })).toBe('boom');
    expect(getUploadErrorMessage({})).toBe('上传失败，请稍后重试');
  });
});
