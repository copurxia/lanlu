import EventSource from 'react-native-sse';

import {apiClient, buildApiUrl} from './client';
import {getSession} from '../auth/session';
import {authHeadersForUrl} from '../utils/httpOrigin';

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
  | {type: 'status'; stage: string}
  | {type: 'step'; step: AssistantStepEvent}
  | {type: 'delta'; content: string}
  | {type: 'done'; toolCalls: string[]; attachments: AssistantAttachment[]}
  | {type: 'error'; message: string};

export interface AssistantStreamHandlers {
  onStatus?: (stage: string) => void;
  onStep?: (step: AssistantStepEvent) => void;
  onDelta?: (content: string) => void;
  onDone?: (toolCalls: string[], attachments: AssistantAttachment[]) => void;
  onError?: (message: string) => void;
}

const UNAVAILABLE_STATUS: AssistantStatus = {
  enabled: false,
  configured: false,
  available: false,
  model: '',
};

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

function safeJsonParse(raw: string): unknown {
  try {
    return JSON.parse(raw);
  } catch {
    return undefined;
  }
}

function normalizeStringArray(value: unknown): string[] {
  if (!Array.isArray(value)) return [];
  return value.filter((item): item is string => typeof item === 'string' && item.length > 0);
}

export function normalizeAttachments(value: unknown): AssistantAttachment[] {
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

export function parseAssistantEvent(eventName: string, rawData: string | null): AssistantSseEvent | null {
  const data = rawData ?? '';
  const parsed = safeJsonParse(data);
  if (eventName === 'status') {
    const stage = isRecord(parsed) && typeof parsed.stage === 'string' ? parsed.stage : '';
    return {type: 'status', stage};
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
    return {type: 'delta', content};
  }
  if (eventName === 'done') {
    const toolCalls = isRecord(parsed) ? normalizeStringArray(parsed.toolCalls) : [];
    const attachments = isRecord(parsed) ? normalizeAttachments(parsed.attachments) : [];
    return {type: 'done', toolCalls, attachments};
  }
  if (eventName === 'error') {
    const message =
      isRecord(parsed) && typeof parsed.message === 'string' ? parsed.message : data;
    return {type: 'error', message: message || 'AI request failed'};
  }
  return null;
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
  async getStatus(): Promise<AssistantStatus> {
    try {
      const response = await apiClient.get('/api/assistant/status');
      const body = response.data;
      const payload = isRecord(body) && 'data' in body ? body.data : body;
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

  async streamChat(
    payload: AssistantChatPayload,
    handlers: AssistantStreamHandlers,
    signal?: AbortSignal,
  ): Promise<void> {
    let authToken: string | null = null;
    let authBaseUrl: string | null = null;
    try {
      const session = await getSession();
      authToken = session.token;
      authBaseUrl = session.server?.baseUrl || null;
    } catch {}

    const url = await buildApiUrl('/api/assistant/chat');
    const headers: Record<string, string> = {
      'Content-Type': 'application/json',
      ...(authHeadersForUrl(url, authBaseUrl, authToken) as Record<string, string>),
    };

    return new Promise<void>(resolve => {
      let settled = false;
      const finish = () => {
        if (settled) return;
        settled = true;
        signal?.removeEventListener('abort', onAbort);
        es.close();
        resolve();
      };
      const onAbort = () => finish();

      const es = new EventSource<'status' | 'step' | 'delta' | 'done' | 'error'>(url, {
        method: 'POST',
        timeout: 0,
        timeoutBeforeConnection: 0,
        headers,
        body: JSON.stringify({
          message: payload.message,
          history: payload.history || [],
          pageContext: payload.pageContext || '',
        }),
        pollingInterval: 0,
      });

      const handleNamedEvent = (name: string) => (event: any) => {
        if (settled) return;
        const parsed = parseAssistantEvent(name, event?.data ?? null);
        if (!parsed) return;
        emitEvent(parsed, handlers);
        if (parsed.type === 'done' || parsed.type === 'error') {
          finish();
        }
      };

      es.addEventListener('status', handleNamedEvent('status') as any);
      es.addEventListener('step', handleNamedEvent('step') as any);
      es.addEventListener('delta', handleNamedEvent('delta') as any);
      es.addEventListener('done', handleNamedEvent('done') as any);
      es.addEventListener('error', (event: any) => {
        if (settled) return;
        const data = typeof event?.data === 'string' ? event.data : '';
        if (data) {
          const parsed = parseAssistantEvent('error', data);
          if (parsed && parsed.type === 'error') {
            handlers.onError?.(parsed.message);
            finish();
            return;
          }
        }
        const message =
          typeof event?.message === 'string' && event.message
            ? parseErrorMessage(event.message, 'AI request failed')
            : 'AI request failed';
        handlers.onError?.(message);
        finish();
      });

      if (signal) {
        if (signal.aborted) {
          finish();
          return;
        }
        signal.addEventListener('abort', onAbort);
      }
    });
  },
};
