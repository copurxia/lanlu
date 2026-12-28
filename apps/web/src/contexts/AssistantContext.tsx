import {
  createContext,
  createSignal,
  onSettled,
  useContext,
  type ParentComponent,
} from 'solid-js';
import {
  AssistantService,
  isMediaAttachment,
  type AssistantChoice,
  type AssistantConversationSummary,
  type AssistantHistoryItem,
  type AssistantAttachment,
  type AssistantStatus,
  type AssistantStepEvent,
  type AssistantStoredMessage,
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
  choices?: AssistantChoice[];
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
  conversationId: string | null;
  conversations: AssistantConversationSummary[];
  loadingConversation: boolean;
  openPanel: () => void;
  closePanel: () => void;
  togglePanel: () => void;
  refreshStatus: () => Promise<void>;
  refreshConversations: () => Promise<void>;
  loadConversation: (id: string) => Promise<void>;
  deleteConversation: (id: string) => Promise<void>;
  clearMessages: () => void;
  cancel: () => void;
  sendMessage: (content: string, pageContext?: string, attachments?: AssistantAttachment[]) => Promise<void>;
}

const UNAVAILABLE_STATUS: AssistantStatus = {
  enabled: false,
  configured: false,
  available: false,
  model: '',
};

const STORAGE_CONVERSATION_KEY = 'lanlu.assistant.conversationId';

const AssistantContext = createContext<AssistantContextType | undefined>(undefined);

let messageSeq = 0;
const nextMessageId = (prefix: string): string => {
  messageSeq += 1;
  return `${prefix}-${Date.now()}-${messageSeq}`;
};

const readStoredConversationId = (): string => {
  if (typeof window === 'undefined') return '';
  try {
    return window.localStorage.getItem(STORAGE_CONVERSATION_KEY) ?? '';
  } catch {
    return '';
  }
};

const writeStoredConversationId = (id: string): void => {
  if (typeof window === 'undefined') return;
  try {
    if (id) {
      window.localStorage.setItem(STORAGE_CONVERSATION_KEY, id);
    } else {
      window.localStorage.removeItem(STORAGE_CONVERSATION_KEY);
    }
  } catch {
    // ignore storage failures (private mode / quota)
  }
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

const mergeChoices = (
  existing: AssistantChoice[] | undefined,
  incoming: AssistantChoice[] | undefined
): AssistantChoice[] | undefined => {
  if (!incoming || incoming.length === 0) return existing;
  const list = existing ? [...existing] : [];
  const seen = new Set(list.map((item) => item.id));
  for (const item of incoming) {
    if (!seen.has(item.id)) {
      seen.add(item.id);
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

const toAssistantMessage = (stored: AssistantStoredMessage): AssistantMessage => {
  const steps: AssistantProcessStep[] = stored.extra.steps.map((step, index) => ({
    id: step.id || `stored-step-${index}`,
    kind: step.kind === 'thinking' ? 'thinking' : 'tool',
    round: step.round,
    tool: step.tool || undefined,
    arguments: step.arguments || undefined,
    status: step.status === 'running' ? 'running' : step.status === 'error' ? 'error' : 'done',
    resultPreview: step.resultPreview || undefined,
  }));
  return {
    id: stored.id,
    role: stored.role,
    content: stored.content,
    steps: steps.length > 0 ? steps : undefined,
    attachments: stored.extra.attachments.length > 0 ? stored.extra.attachments : undefined,
    choices: stored.extra.choices.length > 0 ? stored.extra.choices : undefined,
    toolCalls: stored.extra.toolCalls.length > 0 ? stored.extra.toolCalls : undefined,
    error: stored.extra.error || undefined,
    pending: stored.status === 'streaming',
  };
};

export const AssistantProvider: ParentComponent = (props) => {
  const [statusState, setStatusState] = createSignal<AssistantStatus | null>(null);
  const [panelOpen, setPanelOpen] = createSignal(false);
  const [messageList, setMessageList] = createSignal<AssistantMessage[]>([]);
  const [sendingState, setSendingState] = createSignal(false);
  const [errorState, setErrorState] = createSignal<string | null>(null);
  const [conversationIdState, setConversationIdState] = createSignal<string | null>(null);
  const [conversationsState, setConversationsState] = createSignal<AssistantConversationSummary[]>([]);
  const [loadingConversationState, setLoadingConversationState] = createSignal(false);
  let abortController: AbortController | null = null;
  let recoveryTimer: number | null = null;
  let recoveryToken = 0;

  const refreshStatus = async () => {
    const next = await AssistantService.getStatus();
    setStatusState(next);
    if (!next.available) setPanelOpen(false);
  };

  const refreshConversations = async () => {
    if (!statusState()?.available) {
      setConversationsState([]);
      return;
    }
    const list = await AssistantService.listConversations();
    setConversationsState(list);
  };

  const stopRecovery = () => {
    recoveryToken += 1;
    if (recoveryTimer !== null && typeof window !== 'undefined') {
      window.clearTimeout(recoveryTimer);
    }
    recoveryTimer = null;
  };

  const pollConversation = (id: string) => {
    stopRecovery();
    const token = recoveryToken;
    const startedAt = Date.now();
    const tick = async () => {
      if (token !== recoveryToken || conversationIdState() !== id) return;
      const detail = await AssistantService.getConversation(id);
      if (token !== recoveryToken || conversationIdState() !== id) return;
      if (detail) {
        const mapped = detail.messages.map(toAssistantMessage);
        setMessageList(mapped);
        if (!mapped.some((m) => m.pending)) {
          setSendingState(false);
          void refreshConversations();
          return;
        }
      }
      if (Date.now() - startedAt > 120000) {
        setSendingState(false);
        setMessageList((prev) =>
          prev.map((m) =>
            m.pending ? { ...m, pending: false, steps: settleSteps(m.steps, 'done') } : m
          )
        );
        return;
      }
      if (typeof window !== 'undefined') {
        recoveryTimer = window.setTimeout(() => {
          void tick();
        }, 1200);
      }
    };
    if (typeof window !== 'undefined') {
      recoveryTimer = window.setTimeout(() => {
        void tick();
      }, 600);
    }
  };

  const loadConversation = async (id: string) => {
    if (!id) return;
    stopRecovery();
    setLoadingConversationState(true);
    const detail = await AssistantService.getConversation(id);
    setLoadingConversationState(false);
    if (!detail) {
      if (conversationIdState() === id) {
        setConversationIdState(null);
        writeStoredConversationId('');
      }
      return;
    }
    abortController?.abort();
    abortController = null;
    setErrorState(null);
    setConversationIdState(detail.id);
    writeStoredConversationId(detail.id);
    const mapped = detail.messages.map(toAssistantMessage);
    setMessageList(mapped);
    if (mapped.some((m) => m.pending)) {
      setSendingState(true);
      pollConversation(detail.id);
    } else {
      setSendingState(false);
    }
  };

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
    stopRecovery();
    setSendingState(false);
    setErrorState(null);
    setMessageList([]);
    setConversationIdState(null);
    writeStoredConversationId('');
  };

  const cancel = () => {
    const controller = abortController;
    abortController = null;
    controller?.abort();
    stopRecovery();
    setSendingState(false);
    setMessageList((prev) =>
      prev
        .filter((m) => !(m.pending && m.content.trim().length === 0 && !m.choices?.length))
        .map((m) =>
          m.pending ? { ...m, pending: false, steps: settleSteps(m.steps, 'done') } : m
        )
    );
  };

  const sendMessage = async (
    content: string,
    pageContext: string = '',
    attachments: AssistantAttachment[] = []
  ) => {
    const text = content.trim();
    const mediaAttachments = attachments.filter(isMediaAttachment);
    if (
      (!text && mediaAttachments.length === 0) ||
      sendingState() ||
      !statusState()?.available ||
      messageList().some((m) => m.pending)
    ) {
      return;
    }

    const history: AssistantHistoryItem[] = messageList()
      .filter(
        (m) =>
          !m.pending &&
          !m.error &&
          (m.role === 'user' || m.role === 'assistant') &&
          (m.content.trim().length > 0 ||
            (m.role === 'user' && (m.attachments ?? []).some(isMediaAttachment)))
      )
      .slice(-12)
      .map((m) => ({
        role: m.role,
        content: m.content,
        attachments: (m.attachments ?? []).filter(isMediaAttachment),
      }));

    const userId = nextMessageId('user');
    const assistantId = nextMessageId('assistant');
    setMessageList((prev) => [
      ...prev,
      {
        id: userId,
        role: 'user',
        content: text,
        attachments: mediaAttachments.length > 0 ? mediaAttachments : undefined,
      },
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
                choices: mergeChoices(m.choices, patch.choices),
                pending: false,
              }
            : m
        )
      );
    };

    try {
      await AssistantService.streamChat(
        {
          message: text,
          history,
          pageContext,
          attachments: mediaAttachments,
          sessionId: conversationIdState() ?? '',
        },
        {
          onSession: (sessionId) => {
            setConversationIdState(sessionId);
            writeStoredConversationId(sessionId);
          },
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
          onReset: () => {
            setMessageList((prev) =>
              prev.map((m) => (m.id === assistantId ? { ...m, content: '' } : m))
            );
          },
          onChoice: (choice) => {
            setMessageList((prev) =>
              prev.map((m) =>
                m.id === assistantId
                  ? { ...m, choices: mergeChoices(m.choices, [choice]) }
                  : m
              )
            );
          },
          onDone: (toolCalls, attachments, choices) => {
            finishAssistant({ toolCalls, attachments, choices });
            void refreshConversations();
          },
          onError: (message) => {
            finishAssistant({ error: message }, 'error');
            setErrorState(message);
            void refreshConversations();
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

  const deleteConversation = async (id: string) => {
    const wasCurrent = conversationIdState() === id;
    await AssistantService.deleteConversation(id);
    if (wasCurrent) {
      clearMessages();
    }
    await refreshConversations();
  };

  onSettled(() => {
    void (async () => {
      await refreshStatus();
      if (!statusState()?.available) return;
      void refreshConversations();
      const storedId = readStoredConversationId();
      if (storedId) {
        await loadConversation(storedId);
      }
    })();
  });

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
    get conversationId() {
      return conversationIdState();
    },
    get conversations() {
      return conversationsState();
    },
    get loadingConversation() {
      return loadingConversationState();
    },
    openPanel,
    closePanel,
    togglePanel,
    refreshStatus,
    refreshConversations,
    loadConversation,
    deleteConversation,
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
