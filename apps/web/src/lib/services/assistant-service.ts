import { apiClient, getApiUrl, getAuthToken } from '@/lib/api';
import { extractApiError, parseApiPayload } from '@/lib/utils/api-utils';

export interface AssistantStatus {
  enabled: boolean;
  configured: boolean;
  available: boolean;
  model: string;
}

export interface AssistantHistoryItem {
  role: 'user' | 'assistant';
  content: string;
}

export interface AssistantChatPayload {
  message: string;
  history?: AssistantHistoryItem[];
  pageContext?: string;
}

export interface AssistantAttachment {
  kind: string;
  id: string;
  title: string;
  summary: string;
  tags: string;
  coverAssetId: number;
  pagecount: number;
}

export interface AssistantStepEvent {
  stage: string;
  round: number;
  tool: string;
  arguments: string;
  ok: boolean;
  resultPreview: string;
  attachments: AssistantAttachment[];
}

export type AssistantSseEvent =
  | { type: 'status'; stage: string }
  | { type: 'step'; step: AssistantStepEvent }
  | { type: 'delta'; content: string }
  | { type: 'done'; toolCalls: string[]; attachments: AssistantAttachment[] }
  | { type: 'error'; message: string };

export interface AssistantStreamHandlers {
  onStatus?: (stage: string) => void;
  onStep?: (step: AssistantStepEvent) => void;
  onDelta?: (content: string) => void;
  onDone?: (toolCalls: string[], attachments: AssistantAttachment[]) => void;
  onError?: (message: string) => void;
}

type ApiEnvelope<T> = {
  code?: number;
  message?: string;
  data?: T;
};

const UNAVAILABLE_STATUS: AssistantStatus = {
  enabled: false,
  configured: false,
  available: false,
  model: '',
};

function safeJsonParse(raw: string): unknown {
  try {
    return JSON.parse(raw);
  } catch {
    return undefined;
  }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function normalizeStringArray(value: unknown): string[] {
  if (!Array.isArray(value)) return [];
  return value.filter((item): item is string => typeof item === 'string' && item.length > 0);
}

function normalizeAttachments(value: unknown): AssistantAttachment[] {
  if (!Array.isArray(value)) return [];
  const out: AssistantAttachment[] = [];
  for (const item of value) {
    if (!isRecord(item)) continue;
    const kind = typeof item.kind === 'string' ? item.kind : '';
    const id = typeof item.id === 'string' ? item.id : '';
    if (!kind || !id) continue;
    const coverAssetId = Number(item.coverAssetId);
    const pagecount = Number(item.pagecount);
    out.push({
      kind,
      id,
      title: typeof item.title === 'string' ? item.title : '',
      summary: typeof item.summary === 'string' ? item.summary : '',
      tags: typeof item.tags === 'string' ? item.tags : '',
      coverAssetId: Number.isFinite(coverAssetId) ? coverAssetId : 0,
      pagecount: Number.isFinite(pagecount) ? pagecount : 0,
    });
  }
  return out;
}

/**
 * 解析单个 SSE 事件块（event + data 行）为强类型事件。
 * 无法识别或空数据返回 null，避免上游多推的未知事件打断前端。
 */
export function parseSseBlock(block: string): AssistantSseEvent | null {
  const lines = block.split('\n');
  let eventName = 'message';
  const dataLines: string[] = [];
  for (const rawLine of lines) {
    const line = rawLine.endsWith('\r') ? rawLine.slice(0, -1) : rawLine;
    if (!line || line.startsWith(':')) continue;
    if (line.startsWith('event:')) {
      eventName = line.slice(6).trim();
    } else if (line.startsWith('data:')) {
      const value = line.slice(5);
      dataLines.push(value.startsWith(' ') ? value.slice(1) : value);
    }
  }
  if (dataLines.length === 0) return null;
  const data = dataLines.join('\n');
  const parsed = safeJsonParse(data);

  if (eventName === 'status') {
    const stage = isRecord(parsed) && typeof parsed.stage === 'string' ? parsed.stage : '';
    return { type: 'status', stage };
  }
  if (eventName === 'step') {
    const rec = isRecord(parsed) ? parsed : {};
    const parsedRound = typeof rec.round === 'number' ? rec.round : Number(rec.round);
    return {
      type: 'step',
      step: {
        stage: typeof rec.stage === 'string' ? rec.stage : '',
        round: Number.isFinite(parsedRound) ? parsedRound : 0,
        tool: typeof rec.tool === 'string' ? rec.tool : '',
        arguments: typeof rec.arguments === 'string' ? rec.arguments : '',
        ok: rec.ok !== false,
        resultPreview: typeof rec.resultPreview === 'string' ? rec.resultPreview : '',
        attachments: normalizeAttachments(rec.attachments),
      },
    };
  }
  if (eventName === 'delta') {
    const content = isRecord(parsed) && typeof parsed.content === 'string' ? parsed.content : data;
    return { type: 'delta', content };
  }
  if (eventName === 'done') {
    const toolCalls = isRecord(parsed) ? normalizeStringArray(parsed.toolCalls) : [];
    const attachments = isRecord(parsed) ? normalizeAttachments(parsed.attachments) : [];
    return { type: 'done', toolCalls, attachments };
  }
  if (eventName === 'error') {
    const message = isRecord(parsed) && typeof parsed.message === 'string' ? parsed.message : data;
    return { type: 'error', message: message || 'AI request failed' };
  }
  return null;
}

/**
 * 从累积缓冲区中提取完整 SSE 事件；返回尚未闭合的剩余文本。
 * flush=true 时把末尾没有空行终止的最后一块也解析掉。
 */
export function extractSseEvents(
  buffer: string,
  flush: boolean = false
): { events: AssistantSseEvent[]; rest: string } {
  const normalized = buffer.replace(/\r\n/g, '\n');
  const blocks = normalized.split('\n\n');
  let rest = '';
  if (!flush) {
    rest = blocks.pop() ?? '';
  }
  const events: AssistantSseEvent[] = [];
  for (const block of blocks) {
    if (!block.trim()) continue;
    const event = parseSseBlock(block);
    if (event) events.push(event);
  }
  return { events, rest };
}

function emitEvent(event: AssistantSseEvent, handlers: AssistantStreamHandlers): void {
  switch (event.type) {
    case 'status':
      handlers.onStatus?.(event.stage);
      break;
    case 'step':
      handlers.onStep?.(event.step);
      break;
    case 'delta':
      handlers.onDelta?.(event.content);
      break;
    case 'done':
      handlers.onDone?.(event.toolCalls, event.attachments);
      break;
    case 'error':
      handlers.onError?.(event.message);
      break;
  }
}

function parseErrorMessage(rawBody: string, fallback: string): string {
  const parsed = safeJsonParse(rawBody);
  if (isRecord(parsed)) {
    if (typeof parsed.message === 'string' && parsed.message) return parsed.message;
    if (typeof parsed.error === 'string' && parsed.error) return parsed.error;
  }
  return fallback;
}

export const AssistantService = {
  /**
   * 查询 AI 助手开关与可用状态（不依赖 SSE，失败时返回不可用状态）。
   */
  async getStatus(): Promise<AssistantStatus> {
    try {
      const response = await apiClient.get('/api/assistant/status');
      const body = parseApiPayload<ApiEnvelope<unknown>>(response.data, {});
      const payload = body && isRecord(body) && 'data' in body ? body.data : body;
      if (!isRecord(payload)) return UNAVAILABLE_STATUS;
      const enabled = payload.enabled === true;
      const configured = payload.configured === true;
      return {
        enabled,
        configured,
        available: payload.available === true && enabled && configured,
        model: typeof payload.model === 'string' ? payload.model : '',
      };
    } catch {
      return UNAVAILABLE_STATUS;
    }
  },

  /**
   * 发起对话并消费 SSE 事件（status → delta → done/error）。
   * 返回一个 Promise，流结束或出错后 resolve；错误通过 onError 回调上报。
   */
  async streamChat(
    payload: AssistantChatPayload,
    handlers: AssistantStreamHandlers,
    signal?: AbortSignal
  ): Promise<void> {
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      Accept: 'text/event-stream',
    };
    const token = getAuthToken();
    if (token) headers.Authorization = `Bearer ${token}`;

    let response: Response;
    try {
      response = await fetch(getApiUrl('/api/assistant/chat'), {
        method: 'POST',
        credentials: 'include',
        headers,
        signal,
        body: JSON.stringify({
          message: payload.message,
          history: payload.history ?? [],
          pageContext: payload.pageContext ?? '',
        }),
      });
    } catch (error) {
      if (signal?.aborted) return;
      handlers.onError?.(extractApiError(error, 'AI request failed'));
      return;
    }

    if (!response.ok) {
      let rawBody = '';
      try {
        rawBody = await response.text();
      } catch {
        rawBody = '';
      }
      handlers.onError?.(parseErrorMessage(rawBody, `HTTP ${response.status}`));
      return;
    }
    if (!response.body) {
      handlers.onError?.('Streaming is not supported by this browser');
      return;
    }

    const reader = response.body.getReader();
    const decoder = new TextDecoder();
    let buffer = '';
    let settled = false;
    let sawTerminal = false;
    const wrappedHandlers: AssistantStreamHandlers = {
      onStatus: (stage) => handlers.onStatus?.(stage),
      onStep: (step) => handlers.onStep?.(step),
      onDelta: (content) => handlers.onDelta?.(content),
      onDone: (toolCalls, attachments) => {
        settled = true;
        sawTerminal = true;
        handlers.onDone?.(toolCalls, attachments);
      },
      onError: (message) => {
        settled = true;
        sawTerminal = true;
        handlers.onError?.(message);
      },
    };

    try {
      while (true) {
        const { value, done } = await reader.read();
        if (done) break;
        buffer += decoder.decode(value, { stream: true });
        const extracted = extractSseEvents(buffer, false);
        buffer = extracted.rest;
        for (const event of extracted.events) {
          emitEvent(event, wrappedHandlers);
        }
      }
      buffer += decoder.decode();
      const tail = extractSseEvents(buffer, true);
      for (const event of tail.events) {
        emitEvent(event, wrappedHandlers);
      }
    } catch (error) {
      if (signal?.aborted) {
        try {
          await reader.cancel();
        } catch {
          // ignore cancel failure
        }
        return;
      }
      handlers.onError?.(extractApiError(error, 'AI stream interrupted'));
      return;
    }
    if (!sawTerminal && !settled) {
      handlers.onError?.('AI stream ended unexpectedly');
    }
  },
};
