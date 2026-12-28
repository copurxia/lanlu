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
  attachments?: AssistantAttachment[];
}

export interface AssistantChatPayload {
  message: string;
  history?: AssistantHistoryItem[];
  pageContext?: string;
  attachments?: AssistantAttachment[];
  sessionId?: string;
}

export interface AssistantAttachment {
  kind: string;
  id: string;
  title: string;
  summary: string;
  tags: string;
  coverAssetId: number;
  pagecount: number;
  url: string;
  name: string;
  mimeType: string;
  size: number;
}

export function isMediaAttachment(attachment: AssistantAttachment): boolean {
  return attachment.kind === 'image' || attachment.kind === 'audio' || attachment.kind === 'file';
}

export interface AssistantChoiceOption {
  label: string;
  description: string;
}

export interface AssistantChoice {
  id: string;
  title: string;
  options: AssistantChoiceOption[];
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

export interface AssistantStoredStep {
  id: string;
  kind: string;
  round: number;
  tool: string;
  arguments: string;
  status: string;
  resultPreview: string;
}

export interface AssistantStoredMessageExtra {
  steps: AssistantStoredStep[];
  attachments: AssistantAttachment[];
  choices: AssistantChoice[];
  toolCalls: string[];
  error: string;
}

export interface AssistantStoredMessage {
  id: string;
  role: 'user' | 'assistant';
  content: string;
  status: string;
  createdAt: string;
  updatedAt: string;
  extra: AssistantStoredMessageExtra;
}

export interface AssistantConversationSummary {
  id: string;
  title: string;
  createdAt: string;
  updatedAt: string;
  messageCount: number;
}

export interface AssistantConversationDetail extends AssistantConversationSummary {
  messages: AssistantStoredMessage[];
}

export type AssistantSseEvent =
  | { type: 'session'; sessionId: string }
  | { type: 'status'; stage: string }
  | { type: 'step'; step: AssistantStepEvent }
  | { type: 'delta'; content: string }
  | { type: 'reset' }
  | { type: 'choice'; choice: AssistantChoice }
  | {
      type: 'done';
      toolCalls: string[];
      attachments: AssistantAttachment[];
      choices: AssistantChoice[];
    }
  | { type: 'error'; message: string };

export interface AssistantStreamHandlers {
  onSession?: (sessionId: string) => void;
  onStatus?: (stage: string) => void;
  onStep?: (step: AssistantStepEvent) => void;
  onDelta?: (content: string) => void;
  onReset?: () => void;
  onChoice?: (choice: AssistantChoice) => void;
  onDone?: (
    toolCalls: string[],
    attachments: AssistantAttachment[],
    choices: AssistantChoice[]
  ) => void;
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
    const size = Number(item.size);
    out.push({
      kind,
      id,
      title: typeof item.title === 'string' ? item.title : '',
      summary: typeof item.summary === 'string' ? item.summary : '',
      tags: typeof item.tags === 'string' ? item.tags : '',
      coverAssetId: Number.isFinite(coverAssetId) ? coverAssetId : 0,
      pagecount: Number.isFinite(pagecount) ? pagecount : 0,
      url: typeof item.url === 'string' ? item.url : '',
      name: typeof item.name === 'string' ? item.name : '',
      mimeType: typeof item.mimeType === 'string' ? item.mimeType : '',
      size: Number.isFinite(size) ? size : 0,
    });
  }
  return out;
}

function normalizeChoices(value: unknown): AssistantChoice[] {
  if (!Array.isArray(value)) return [];
  const out: AssistantChoice[] = [];
  for (const item of value) {
    if (!isRecord(item)) continue;
    const id = typeof item.id === 'string' ? item.id : '';
    const title = typeof item.title === 'string' ? item.title : '';
    if (!id || !title) continue;
    const rawOptions = Array.isArray(item.options) ? item.options : [];
    const options: AssistantChoiceOption[] = [];
    for (const option of rawOptions) {
      if (!isRecord(option)) continue;
      const label = typeof option.label === 'string' ? option.label.trim() : '';
      if (!label) continue;
      options.push({
        label,
        description: typeof option.description === 'string' ? option.description : '',
      });
    }
    if (options.length === 0) continue;
    out.push({ id, title, options });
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

  if (eventName === 'session') {
    const rec = isRecord(parsed) ? parsed : {};
    const sessionId =
      typeof rec.sessionId === 'string'
        ? rec.sessionId
        : typeof rec.conversationId === 'string'
          ? rec.conversationId
          : '';
    if (!sessionId) return null;
    return { type: 'session', sessionId };
  }
  if (eventName === 'status') {
    const stage = isRecord(parsed) && typeof parsed.stage === 'string' ? parsed.stage : '';
    return { type: 'status', stage };
  }
  if (eventName === 'reset') {
    return { type: 'reset' };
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
  if (eventName === 'choice') {
    const choices = normalizeChoices(isRecord(parsed) ? [parsed] : []);
    if (choices.length === 0) return null;
    return { type: 'choice', choice: choices[0] };
  }
  if (eventName === 'done') {
    const toolCalls = isRecord(parsed) ? normalizeStringArray(parsed.toolCalls) : [];
    const attachments = isRecord(parsed) ? normalizeAttachments(parsed.attachments) : [];
    const choices = isRecord(parsed) ? normalizeChoices(parsed.choices) : [];
    return { type: 'done', toolCalls, attachments, choices };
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
    case 'session':
      handlers.onSession?.(event.sessionId);
      break;
    case 'status':
      handlers.onStatus?.(event.stage);
      break;
    case 'step':
      handlers.onStep?.(event.step);
      break;
    case 'delta':
      handlers.onDelta?.(event.content);
      break;
    case 'reset':
      handlers.onReset?.();
      break;
    case 'choice':
      handlers.onChoice?.(event.choice);
      break;
    case 'done':
      handlers.onDone?.(event.toolCalls, event.attachments, event.choices);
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

function defaultAttachmentName(mimeType: string): string {
  const mime = mimeType.toLowerCase();
  if (mime.startsWith('image/')) {
    const ext = mime.slice(6).split(';')[0].replace('jpeg', 'jpg').replace('svg+xml', 'svg');
    return `image.${ext || 'png'}`;
  }
  if (mime.startsWith('audio/')) {
    if (mime.includes('mp4')) return 'audio.m4a';
    if (mime.includes('ogg')) return 'audio.ogg';
    if (mime.includes('mpeg')) return 'audio.mp3';
    return 'audio.webm';
  }
  if (mime === 'application/pdf') return 'document.pdf';
  if (mime.startsWith('text/')) return 'document.txt';
  return 'attachment.bin';
}

function readBlobAsDataUrl(blob: Blob): Promise<string> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => {
      if (typeof reader.result === 'string') {
        resolve(reader.result);
      } else {
        reject(new Error('Failed to read attachment'));
      }
    };
    reader.onerror = () => reject(reader.error ?? new Error('Failed to read attachment'));
    reader.readAsDataURL(blob);
  });
}

function normalizeStoredStep(value: unknown, index: number): AssistantStoredStep | null {
  if (!isRecord(value)) return null;
  const kind = typeof value.kind === 'string' ? value.kind : '';
  if (!kind) return null;
  const parsedRound = Number(value.round);
  return {
    id: typeof value.id === 'string' && value.id ? value.id : `stored-step-${index}`,
    kind,
    round: Number.isFinite(parsedRound) ? parsedRound : 0,
    tool: typeof value.tool === 'string' ? value.tool : '',
    arguments: typeof value.arguments === 'string' ? value.arguments : '',
    status: typeof value.status === 'string' && value.status ? value.status : 'done',
    resultPreview: typeof value.resultPreview === 'string' ? value.resultPreview : '',
  };
}

function normalizeStoredMessage(raw: unknown): AssistantStoredMessage | null {
  if (!isRecord(raw)) return null;
  const id = typeof raw.id === 'string' ? raw.id : '';
  const role = raw.role === 'user' || raw.role === 'assistant' ? raw.role : null;
  if (!id || !role) return null;
  const rawExtra = isRecord(raw.extra) ? raw.extra : {};
  const steps: AssistantStoredStep[] = [];
  if (Array.isArray(rawExtra.steps)) {
    for (let i = 0; i < rawExtra.steps.length; i += 1) {
      const step = normalizeStoredStep(rawExtra.steps[i], i);
      if (step) steps.push(step);
    }
  }
  return {
    id,
    role,
    content: typeof raw.content === 'string' ? raw.content : '',
    status: typeof raw.status === 'string' ? raw.status : 'done',
    createdAt: typeof raw.createdAt === 'string' ? raw.createdAt : '',
    updatedAt: typeof raw.updatedAt === 'string' ? raw.updatedAt : '',
    extra: {
      steps,
      attachments: normalizeAttachments(rawExtra.attachments),
      choices: normalizeChoices(rawExtra.choices),
      toolCalls: normalizeStringArray(rawExtra.toolCalls),
      error: typeof rawExtra.error === 'string' ? rawExtra.error : '',
    },
  };
}

function normalizeConversationSummary(raw: unknown): AssistantConversationSummary | null {
  if (!isRecord(raw)) return null;
  const id = typeof raw.id === 'string' ? raw.id : '';
  if (!id) return null;
  const messageCount = Number(raw.messageCount);
  return {
    id,
    title: typeof raw.title === 'string' ? raw.title : '',
    createdAt: typeof raw.createdAt === 'string' ? raw.createdAt : '',
    updatedAt: typeof raw.updatedAt === 'string' ? raw.updatedAt : '',
    messageCount: Number.isFinite(messageCount) ? messageCount : 0,
  };
}

function normalizeConversationDetail(raw: unknown): AssistantConversationDetail | null {
  const summary = normalizeConversationSummary(raw);
  if (!summary || !isRecord(raw)) return null;
  const rawMessages = Array.isArray(raw.messages) ? raw.messages : [];
  const messages: AssistantStoredMessage[] = [];
  for (const item of rawMessages) {
    const message = normalizeStoredMessage(item);
    if (message) messages.push(message);
  }
  return { ...summary, messages };
}

function buildJsonHeaders(): Record<string, string> {
  const headers: Record<string, string> = { Accept: 'application/json' };
  const token = getAuthToken();
  if (token) headers.Authorization = `Bearer ${token}`;
  return headers;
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
   * 上传单个附件（图片/音频/文件，最大 10MB），返回服务端附件元数据。
   */
  async uploadAttachment(file: Blob, fallbackName?: string): Promise<AssistantAttachment> {
    const mimeType = file.type || 'application/octet-stream';
    const fileName =
      typeof File !== 'undefined' && file instanceof File && file.name
        ? file.name
        : fallbackName || defaultAttachmentName(mimeType);
    const data = await readBlobAsDataUrl(file);
    const headers: Record<string, string> = { 'Content-Type': 'application/json' };
    const token = getAuthToken();
    if (token) headers.Authorization = `Bearer ${token}`;
    let response: Response;
    try {
      response = await fetch(getApiUrl('/api/assistant/attachments'), {
        method: 'POST',
        credentials: 'include',
        headers,
        body: JSON.stringify({ name: fileName, mimeType, data }),
      });
    } catch (error) {
      throw new Error(extractApiError(error, 'Attachment upload failed'));
    }
    const rawBody = await response.text();
    const parsed = safeJsonParse(rawBody);
    if (!response.ok) {
      throw new Error(parseErrorMessage(rawBody, `Upload failed (HTTP ${response.status})`));
    }
    const payload = isRecord(parsed) && 'data' in parsed ? parsed.data : parsed;
    const attachments = normalizeAttachments([payload]);
    if (attachments.length === 0) {
      throw new Error('Invalid attachment response');
    }
    return attachments[0];
  },

  /**
   * 获取当前用户的助手会话列表。
   */
  async listConversations(): Promise<AssistantConversationSummary[]> {
    try {
      const response = await fetch(getApiUrl('/api/assistant/conversations'), {
        credentials: 'include',
        headers: buildJsonHeaders(),
      });
      if (!response.ok) return [];
      const parsed = safeJsonParse(await response.text());
      const payload = isRecord(parsed) && 'data' in parsed ? parsed.data : parsed;
      if (!Array.isArray(payload)) return [];
      const out: AssistantConversationSummary[] = [];
      for (const item of payload) {
        const summary = normalizeConversationSummary(item);
        if (summary) out.push(summary);
      }
      return out;
    } catch {
      return [];
    }
  },

  /**
   * 获取会话详情（含消息、执行步骤、附件与选择卡片），用于切换历史与刷新恢复。
   */
  async getConversation(id: string): Promise<AssistantConversationDetail | null> {
    if (!id) return null;
    try {
      const response = await fetch(
        getApiUrl(`/api/assistant/conversations/${encodeURIComponent(id)}`),
        { credentials: 'include', headers: buildJsonHeaders() }
      );
      if (!response.ok) return null;
      const parsed = safeJsonParse(await response.text());
      const payload = isRecord(parsed) && 'data' in parsed ? parsed.data : parsed;
      return normalizeConversationDetail(payload);
    } catch {
      return null;
    }
  },

  /**
   * 删除一个会话。
   */
  async deleteConversation(id: string): Promise<boolean> {
    if (!id) return false;
    try {
      const response = await fetch(
        getApiUrl(`/api/assistant/conversations/${encodeURIComponent(id)}`),
        { method: 'DELETE', credentials: 'include', headers: buildJsonHeaders() }
      );
      return response.ok;
    } catch {
      return false;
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
          history: (payload.history ?? []).map((item) => ({
            role: item.role,
            content: item.content,
            attachments: (item.attachments ?? []).map((att) => ({ id: att.id })),
          })),
          pageContext: payload.pageContext ?? '',
          attachments: (payload.attachments ?? []).map((att) => ({ id: att.id })),
          sessionId: payload.sessionId ?? '',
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
      onSession: (sessionId) => handlers.onSession?.(sessionId),
      onStatus: (stage) => handlers.onStatus?.(stage),
      onStep: (step) => handlers.onStep?.(step),
      onDelta: (content) => handlers.onDelta?.(content),
      onReset: () => handlers.onReset?.(),
      onChoice: (choice) => handlers.onChoice?.(choice),
      onDone: (toolCalls, attachments, choices) => {
        settled = true;
        sawTerminal = true;
        handlers.onDone?.(toolCalls, attachments, choices);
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
