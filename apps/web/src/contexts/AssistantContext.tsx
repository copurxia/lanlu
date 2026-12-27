import {
  createContext,
  createSignal,
  onSettled,
  useContext,
  type ParentComponent,
} from 'solid-js';
import {
  AssistantService,
  type AssistantHistoryItem,
  type AssistantAttachment,
  type AssistantStatus,
  type AssistantStepEvent,
} from '@/lib/services/assistant-service';
import { extractApiError } from '@/lib/utils/api-utils';

export interface AssistantProcessStep {
  id: string;
  kind: 'thinking' | 'tool';
  round: number;
  tool?: string;
  arguments?: string;
  status: 'running' | 'done' | 'error';
  resultPreview?: string;
}

export interface AssistantMessage {
  id: string;
  role: 'user' | 'assistant';
  content: string;
  steps?: AssistantProcessStep[];
  attachments?: AssistantAttachment[];
  toolCalls?: string[];
  error?: string;
  pending?: boolean;
}

interface AssistantContextType {
  status: AssistantStatus | null;
  available: boolean;
  model: string;
  open: boolean;
  messages: AssistantMessage[];
  sending: boolean;
  error: string | null;
  openPanel: () => void;
  closePanel: () => void;
  togglePanel: () => void;
  refreshStatus: () => Promise<void>;
  clearMessages: () => void;
  cancel: () => void;
  sendMessage: (content: string, pageContext?: string) => Promise<void>;
}

const UNAVAILABLE_STATUS: AssistantStatus = {
  enabled: false,
  configured: false,
  available: false,
  model: '',
};

const AssistantContext = createContext<AssistantContextType | undefined>(undefined);

let messageSeq = 0;
const nextMessageId = (prefix: string): string => {
  messageSeq += 1;
  return `${prefix}-${Date.now()}-${messageSeq}`;
};

const mergeAttachments = (
  existing: AssistantAttachment[] | undefined,
  incoming: AssistantAttachment[] | undefined
): AssistantAttachment[] | undefined => {
  if (!incoming || incoming.length === 0) return existing;
  const list = existing ? [...existing] : [];
  const seen = new Set(list.map((item) => `${item.kind}:${item.id}`));
  for (const item of incoming) {
    const key = `${item.kind}:${item.id}`;
    if (!seen.has(key)) {
      seen.add(key);
      list.push(item);
    }
  }
  return list;
};

const settleSteps = (
  steps: AssistantProcessStep[] | undefined,
  status: 'done' | 'error'
): AssistantProcessStep[] | undefined => {
  if (!steps || steps.length === 0) return steps;
  return steps.map((step) => (step.status === 'running' ? { ...step, status } : step));
};

const applyStep = (
  steps: AssistantProcessStep[],
  event: AssistantStepEvent
): AssistantProcessStep[] => {
  const next = steps.map((step) => ({ ...step }));
  if (event.stage === 'thinking') {
    next.push({
      id: nextMessageId('step'),
      kind: 'thinking',
      round: event.round,
      status: 'running',
    });
    return next;
  }
  if (event.stage === 'tool_start') {
    for (const step of next) {
      if (step.kind === 'thinking' && step.status === 'running') {
        step.status = 'done';
      }
    }
    next.push({
      id: nextMessageId('step'),
      kind: 'tool',
      round: event.round,
      tool: event.tool,
      arguments: event.arguments,
      status: 'running',
    });
    return next;
  }
  if (event.stage === 'tool_end') {
    for (let i = next.length - 1; i >= 0; i -= 1) {
      const step = next[i];
      if (
        step.kind === 'tool' &&
        step.round === event.round &&
        step.tool === event.tool &&
        step.status === 'running'
      ) {
        next[i] = {
          ...step,
          status: event.ok ? 'done' : 'error',
          resultPreview: event.resultPreview,
        };
        return next;
      }
    }
    for (const step of next) {
      if (step.kind === 'thinking' && step.status === 'running') {
        step.status = 'done';
      }
    }
    next.push({
      id: nextMessageId('step'),
      kind: 'tool',
      round: event.round,
      tool: event.tool,
      arguments: event.arguments,
      status: event.ok ? 'done' : 'error',
      resultPreview: event.resultPreview,
    });
  }
  return next;
};

export const AssistantProvider: ParentComponent = (props) => {
  const [statusState, setStatusState] = createSignal<AssistantStatus | null>(null);
  const [panelOpen, setPanelOpen] = createSignal(false);
  const [messageList, setMessageList] = createSignal<AssistantMessage[]>([]);
  const [sendingState, setSendingState] = createSignal(false);
  const [errorState, setErrorState] = createSignal<string | null>(null);
  let abortController: AbortController | null = null;

  const refreshStatus = async () => {
    const next = await AssistantService.getStatus();
    setStatusState(next);
    if (!next.available) setPanelOpen(false);
  };

  onSettled(() => {
    void refreshStatus();
  });

  const openPanel = () => {
    if (statusState()?.available) setPanelOpen(true);
  };

  const closePanel = () => {
    setPanelOpen(false);
  };

  const togglePanel = () => {
    if (panelOpen()) {
      setPanelOpen(false);
    } else {
      openPanel();
    }
  };

  const clearMessages = () => {
    abortController?.abort();
    abortController = null;
    setSendingState(false);
    setErrorState(null);
    setMessageList([]);
  };

  const cancel = () => {
    const controller = abortController;
    abortController = null;
    controller?.abort();
    setSendingState(false);
    setMessageList((prev) =>
      prev
        .filter((m) => !(m.pending && m.content.trim().length === 0))
        .map((m) =>
          m.pending ? { ...m, pending: false, steps: settleSteps(m.steps, 'done') } : m
        )
    );
  };

  const sendMessage = async (content: string, pageContext: string = '') => {
    const text = content.trim();
    if (!text || sendingState() || !statusState()?.available) return;

    const history: AssistantHistoryItem[] = messageList()
      .filter(
        (m) =>
          !m.pending &&
          !m.error &&
          (m.role === 'user' || m.role === 'assistant') &&
          m.content.trim().length > 0
      )
      .slice(-12)
      .map((m) => ({ role: m.role, content: m.content }));

    const userId = nextMessageId('user');
    const assistantId = nextMessageId('assistant');
    setMessageList((prev) => [
      ...prev,
      { id: userId, role: 'user', content: text },
      { id: assistantId, role: 'assistant', content: '', pending: true },
    ]);
    setSendingState(true);
    setErrorState(null);

    const controller = new AbortController();
    abortController = controller;

    const finishAssistant = (
      patch: Partial<AssistantMessage>,
      stepStatus: 'done' | 'error' = 'done'
    ) => {
      setMessageList((prev) =>
        prev.map((m) =>
          m.id === assistantId
            ? {
                ...m,
                ...patch,
                steps: settleSteps(patch.steps ?? m.steps, stepStatus),
                attachments: mergeAttachments(m.attachments, patch.attachments),
                pending: false,
              }
            : m
        )
      );
    };

    try {
      await AssistantService.streamChat(
        { message: text, history, pageContext },
        {
          onStep: (step) => {
            setMessageList((prev) =>
              prev.map((m) =>
                m.id === assistantId
                  ? {
                      ...m,
                      steps: applyStep(m.steps ?? [], step),
                      attachments: mergeAttachments(m.attachments, step.attachments),
                    }
                  : m
              )
            );
          },
          onDelta: (chunk) => {
            setMessageList((prev) =>
              prev.map((m) =>
                m.id === assistantId
                  ? { ...m, content: m.content + chunk, steps: settleSteps(m.steps, 'done') }
                  : m
              )
            );
          },
          onDone: (toolCalls, attachments) => {
            finishAssistant({ toolCalls, attachments });
          },
          onError: (message) => {
            finishAssistant({ error: message }, 'error');
            setErrorState(message);
          },
        },
        controller.signal
      );
    } catch (err) {
      if (!controller.signal.aborted) {
        const message = extractApiError(err, 'AI request failed');
        finishAssistant({ error: message }, 'error');
        setErrorState(message);
      }
    } finally {
      if (abortController === controller) abortController = null;
      setSendingState(false);
      setMessageList((prev) =>
        prev.map((m) =>
          m.id === assistantId && m.pending
            ? { ...m, pending: false, steps: settleSteps(m.steps, 'done') }
            : m
        )
      );
    }
  };

  const value: AssistantContextType = {
    get status() {
      return statusState() ?? UNAVAILABLE_STATUS;
    },
    get available() {
      return statusState()?.available === true;
    },
    get model() {
      return statusState()?.model ?? '';
    },
    get open() {
      return panelOpen();
    },
    get messages() {
      return messageList();
    },
    get sending() {
      return sendingState();
    },
    get error() {
      return errorState();
    },
    openPanel,
    closePanel,
    togglePanel,
    refreshStatus,
    clearMessages,
    cancel,
    sendMessage,
  };

  return <AssistantContext value={value}>{props.children}</AssistantContext>;
};

export function useAssistant() {
  const context = useContext(AssistantContext);
  if (context === undefined) {
    throw new Error('useAssistant must be used within an AssistantProvider');
  }
  return context;
}
