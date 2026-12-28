import { For, Show, createSignal, createTrackedEffect, onCleanup } from 'solid-js';
import { useLocation } from '@solidjs/router';
import { Sparkles, LoaderCircle, SendHorizontal, Trash2, X, CheckCircle, XCircle, ChevronDown, Paperclip, Mic, Square, Clock, Plus } from '@lucide/solid';
import { Button } from '@/components/ui/button';
import { Sheet, SheetContent, SheetTitle } from '@/components/ui/sheet';
import { useLanguage } from '@/contexts/LanguageContext';
import { useAssistant, type AssistantMessage } from '@/contexts/AssistantContext';
import { AssistantAttachments } from '@/components/assistant/AssistantAttachments';
import { AssistantChoiceCard } from '@/components/assistant/AssistantChoiceCard';
import { AssistantMarkdown } from '@/components/assistant/AssistantMarkdown';
import { AssistantService, isMediaAttachment, type AssistantAttachment } from '@/lib/services/assistant-service';
import { useMediaQuery } from '@/components/ui/unified-menu/hooks/use-media-query';
import { cn } from '@/lib/utils/utils';

const MAX_ATTACHMENTS = 4;
const MAX_ATTACHMENT_BYTES = 10 * 1024 * 1024;

function formatConversationTime(raw: string): string {
  if (!raw) return '';
  const normalized = raw.trim().replace(' ', 'T');
  const parsed = new Date(normalized);
  if (!Number.isNaN(parsed.getTime())) {
    const pad = (value: number) => String(value).padStart(2, '0');
    return `${parsed.getFullYear()}-${pad(parsed.getMonth() + 1)}-${pad(parsed.getDate())} ${pad(parsed.getHours())}:${pad(parsed.getMinutes())}`;
  }
  return raw.trim().slice(0, 16);
}

interface PanelBodyProps {
  onClose: () => void;
}

function AssistantPanelBody(props: PanelBodyProps) {
  const assistant = useAssistant();
  const { t } = useLanguage();
  const location = useLocation();
  const [input, setInput] = createSignal('');
  const [uploads, setUploads] = createSignal<AssistantAttachment[]>([]);
  const [uploadingCount, setUploadingCount] = createSignal(0);
  const [uploadError, setUploadError] = createSignal('');
  const [recording, setRecording] = createSignal(false);
  const [openProcessIds, setOpenProcessIds] = createSignal<Record<string, boolean>>({});
  const [showHistory, setShowHistory] = createSignal(false);
  let textareaRef: HTMLTextAreaElement | undefined;
  let fileInputRef: HTMLInputElement | undefined;
  let mediaRecorder: MediaRecorder | null = null;
  let recordStream: MediaStream | null = null;
  let recordChunks: Blob[] = [];

  const stopRecordTracks = () => {
    recordStream?.getTracks().forEach((track) => track.stop());
    recordStream = null;
  };

  const uploadFiles = async (files: File[]) => {
    if (files.length === 0) return;
    setUploadError('');
    const remaining = MAX_ATTACHMENTS - uploads().length;
    if (remaining <= 0) {
      setUploadError(t('assistant.tooManyAttachments'));
      return;
    }
    if (files.length > remaining) {
      setUploadError(t('assistant.tooManyAttachments'));
    }
    const selected = files.slice(0, remaining);
    for (const file of selected) {
      if (file.size > MAX_ATTACHMENT_BYTES) {
        setUploadError(t('assistant.attachmentTooLarge'));
        continue;
      }
      setUploadingCount((count) => count + 1);
      try {
        const uploaded = await AssistantService.uploadAttachment(file);
        setUploads((prev) => (prev.length >= MAX_ATTACHMENTS ? prev : [...prev, uploaded]));
      } catch (error) {
        const message = error instanceof Error ? error.message : String(error);
        setUploadError(t('assistant.uploadFailed', { message }));
      } finally {
        setUploadingCount((count) => Math.max(0, count - 1));
      }
    }
  };

  const startRecording = async () => {
    if (uploads().length >= MAX_ATTACHMENTS) {
      setUploadError(t('assistant.tooManyAttachments'));
      return;
    }
    if (
      typeof navigator === 'undefined' ||
      !navigator.mediaDevices?.getUserMedia ||
      typeof MediaRecorder === 'undefined'
    ) {
      setUploadError(t('assistant.recordUnsupported'));
      return;
    }
    setUploadError('');
    try {
      const stream = await navigator.mediaDevices.getUserMedia({ audio: true });
      recordStream = stream;
      const recorder = new MediaRecorder(stream);
      mediaRecorder = recorder;
      recordChunks = [];
      recorder.ondataavailable = (event) => {
        if (event.data && event.data.size > 0) recordChunks.push(event.data);
      };
      recorder.onstop = () => {
        const mime = recorder.mimeType || 'audio/webm';
        const blob = new Blob(recordChunks, { type: mime });
        recordChunks = [];
        mediaRecorder = null;
        stopRecordTracks();
        setRecording(false);
        if (blob.size > 0) {
          const ext = mime.includes('mp4') ? 'm4a' : mime.includes('ogg') ? 'ogg' : 'webm';
          const file = new File([blob], `voice-${Date.now()}.${ext}`, { type: mime });
          void uploadFiles([file]);
        }
      };
      recorder.start();
      setRecording(true);
    } catch {
      mediaRecorder = null;
      stopRecordTracks();
      setRecording(false);
      setUploadError(t('assistant.recordFailed'));
    }
  };

  const toggleRecording = () => {
    if (recording()) {
      try {
        mediaRecorder?.stop();
      } catch {
        setRecording(false);
      }
      return;
    }
    void startRecording();
  };

  const removeUpload = (id: string) => {
    setUploads((prev) => prev.filter((item) => item.id !== id));
  };

  void assistant.refreshConversations();

  onCleanup(() => {
    if (mediaRecorder) {
      mediaRecorder.onstop = null;
      try {
        if (mediaRecorder.state !== 'inactive') mediaRecorder.stop();
      } catch {
        // ignore recorder stop failures on unmount
      }
    }
    mediaRecorder = null;
    recordChunks = [];
    stopRecordTracks();
  });

  const toggleProcess = (id: string) => {
    setOpenProcessIds((prev) => ({ ...prev, [id]: !prev[id] }));
  };
  let listRef: HTMLDivElement | undefined;

  const suggestions = () => [
    t('assistant.suggestion1'),
    t('assistant.suggestion2'),
    t('assistant.suggestion3'),
    t('assistant.suggestion4'),
  ];

  const toolLabel = (name?: string) => {
    if (!name) return '';
    const key = `assistant.tools.${name}`;
    const label = t(key);
    return label === key ? name : label;
  };

  const buildPageContext = () => {
    const path = location.pathname ?? '/';
    return path === '/' ? '' : `当前页面路径: ${path}`;
  };

  const send = async () => {
    const text = input().trim();
    const files = uploads();
    if ((!text && files.length === 0) || assistant.sending || uploadingCount() > 0) return;
    setInput('');
    setUploads([]);
    setUploadError('');
    await assistant.sendMessage(text, buildPageContext(), files);
  };

  const onKeyDown = (e: KeyboardEvent) => {
    if (e.key !== 'Enter' || e.shiftKey || e.isComposing) return;
    e.preventDefault();
    void send();
  };

  const applySuggestion = (text: string) => {
    setInput(text);
    textareaRef?.focus();
  };

  createTrackedEffect(() => {
    // 订阅消息列表、内容与发送状态，任何变化后滚动到底部
    const snapshot = assistant.messages
      .map(
        (m) =>
          `${m.id}:${m.content.length}:${m.pending ? '1' : '0'}:${m.error ?? ''}:${(m.steps ?? [])
            .map((s) => `${s.kind}:${s.status}:${s.tool ?? ''}`)
            .join(',')}:${(m.attachments ?? []).map((a) => `${a.kind}:${a.id}`).join(',')}`
      )
      .join('|');
    void snapshot;
    void assistant.sending;
    const el = listRef;
    if (!el) return;
    queueMicrotask(() => {
      el.scrollTop = el.scrollHeight;
    });
  });

  const renderMessage = (message: AssistantMessage) => {
    const isUser = message.role === 'user';
    if (isUser) {
      const media = (message.attachments ?? []).filter(isMediaAttachment);
      return (
        <div class="flex justify-end">
          <div class="flex max-w-[85%] min-w-0 flex-col items-end gap-2">
            <Show when={message.content.trim().length > 0}>
              <div class="max-w-full min-w-0 break-words rounded-2xl bg-muted px-3.5 py-2.5 text-sm leading-relaxed text-foreground">
                <AssistantMarkdown content={message.content} />
              </div>
            </Show>
            <Show when={media.length > 0}>
              <div class="max-w-full">
                <AssistantAttachments attachments={media} />
              </div>
            </Show>
          </div>
        </div>
      );
    }

    const steps = message.steps ?? [];
    const runningStep = [...steps].reverse().find((step) => step.status === 'running');
    const hasErrorStep = steps.some((step) => step.status === 'error');
    const processSummary = message.pending
      ? runningStep?.kind === 'tool'
        ? t('assistant.runningTool', { tool: toolLabel(runningStep.tool) })
        : t('assistant.thinking')
      : t('assistant.processSummary', { count: String(steps.length) });

    return (
      <div class="flex gap-2.5">
        <div class="mt-0.5 flex h-6 w-6 shrink-0 items-center justify-center rounded-full bg-primary/10 text-primary">
          <Sparkles class="h-3.5 w-3.5" />
        </div>
        <div class="min-w-0 flex-1 space-y-2">
          <Show when={steps.length > 0 || message.pending}>
            <div>
              <Show
                when={steps.length > 0}
                fallback={
                  <div class="flex items-center gap-1.5 text-xs text-muted-foreground">
                    <LoaderCircle class="h-3.5 w-3.5 animate-spin" />
                    <span>{t('assistant.thinking')}</span>
                  </div>
                }
              >
                <button
                  type="button"
                  class="flex w-full items-center gap-1.5 py-0.5 text-left text-xs text-muted-foreground transition-colors hover:text-foreground"
                  onClick={() => toggleProcess(message.id)}
                  aria-expanded={openProcessIds()[message.id] ? 'true' : 'false'}
                >
                  <Show
                    when={message.pending}
                    fallback={
                      <Show
                        when={hasErrorStep}
                        fallback={<CheckCircle class="h-3.5 w-3.5 shrink-0 text-green-600" />}
                      >
                        <XCircle class="h-3.5 w-3.5 shrink-0 text-destructive" />
                      </Show>
                    }
                  >
                    <LoaderCircle class="h-3.5 w-3.5 shrink-0 animate-spin" />
                  </Show>
                  <span class="min-w-0 flex-1 truncate">{processSummary}</span>
                  <ChevronDown
                    class={cn(
                      'h-3.5 w-3.5 shrink-0 transition-transform duration-200',
                      openProcessIds()[message.id] && 'rotate-180'
                    )}
                  />
                </button>
                <Show when={openProcessIds()[message.id]}>
                  <div class="mt-1.5 space-y-2 border-l border-border/70 pl-3">
                    <For each={steps}>
                      {(step) => (
                        <div class="flex items-start gap-1.5 text-[11px] text-muted-foreground">
                          <Show
                            when={step.status === 'running'}
                            fallback={
                              <Show
                                when={step.status === 'done'}
                                fallback={<XCircle class="mt-0.5 h-3 w-3 shrink-0 text-destructive" />}
                              >
                                <CheckCircle class="mt-0.5 h-3 w-3 shrink-0 text-green-600" />
                              </Show>
                            }
                          >
                            <LoaderCircle class="mt-0.5 h-3 w-3 shrink-0 animate-spin" />
                          </Show>
                          <div class="min-w-0 flex-1">
                            <div class="flex flex-wrap items-center gap-1">
                              <span class="text-foreground/80">
                                {step.kind === 'thinking'
                                  ? step.status === 'running'
                                    ? t('assistant.stepThinking', { round: String(step.round) })
                                    : t('assistant.stepThought', { round: String(step.round) })
                                  : t('assistant.stepToolCall', {
                                      round: String(step.round),
                                      tool: toolLabel(step.tool),
                                    })}
                              </span>
                              <Show when={step.status === 'error'}>
                                <span class="text-destructive">{t('assistant.stepFailed')}</span>
                              </Show>
                            </div>
                            <Show when={step.arguments}>
                              <code
                                class="mt-0.5 block truncate font-mono text-[10px] text-muted-foreground"
                                title={step.arguments}
                              >
                                {step.arguments}
                              </code>
                            </Show>
                            <Show when={step.resultPreview}>
                              <details class="mt-0.5">
                                <summary class="cursor-pointer select-none text-[10px] text-muted-foreground hover:text-foreground">
                                  {t('assistant.stepDetails')}
                                </summary>
                                <pre class="mt-1 max-h-32 overflow-auto whitespace-pre-wrap break-all rounded-md bg-muted/50 p-2 font-mono text-[10px] text-foreground/75">
                                  {step.resultPreview}
                                </pre>
                              </details>
                            </Show>
                          </div>
                        </div>
                      )}
                    </For>
                  </div>
                </Show>
              </Show>
            </div>
          </Show>

          <Show when={message.pending && message.content.length === 0}>
            <div class="flex items-center gap-1 py-1" role="status" aria-label={t('assistant.typing')}>
              <span class="sr-only">{t('assistant.typing')}</span>
              <span class="h-1.5 w-1.5 animate-bounce rounded-full bg-muted-foreground/70" style={{ 'animation-delay': '0ms' }} />
              <span class="h-1.5 w-1.5 animate-bounce rounded-full bg-muted-foreground/70" style={{ 'animation-delay': '120ms' }} />
              <span class="h-1.5 w-1.5 animate-bounce rounded-full bg-muted-foreground/70" style={{ 'animation-delay': '240ms' }} />
            </div>
          </Show>
          <Show when={message.content.length > 0}>
            <AssistantMarkdown content={message.content} streaming={message.pending === true} />
          </Show>
          <Show when={message.attachments && message.attachments!.length > 0}>
            <AssistantAttachments attachments={message.attachments!} />
          </Show>
          <Show when={message.choices && message.choices!.length > 0}>
            <AssistantChoiceCard choices={message.choices!} />
          </Show>
          <Show when={message.error}>
            <div class="text-xs text-destructive">{message.error}</div>
          </Show>
          <Show
            when={
              message.toolCalls &&
              message.toolCalls!.length > 0 &&
              (!message.steps || message.steps.length === 0)
            }
          >
            <div class="flex flex-wrap items-center gap-1 text-[11px] text-muted-foreground">
              <span>
                {t('assistant.toolCalls', { tools: message.toolCalls!.map((name) => toolLabel(name)).join(', ') })}
              </span>
            </div>
          </Show>
        </div>
      </div>
    );
  };

  return (
    <div class="flex h-full min-h-0 flex-col">
      <div class="flex items-center justify-between gap-2 border-b border-border/70 px-4 py-3">
        <div class="min-w-0">
          <SheetTitle class="flex items-center gap-2 text-base">
            <Sparkles class="h-4 w-4 text-primary" />
            <span>{t('assistant.title')}</span>
          </SheetTitle>
          <Show when={assistant.model}>
            <div class="truncate text-xs text-muted-foreground">{assistant.model}</div>
          </Show>
        </div>
        <div class="flex items-center gap-1">
          <Button
            type="button"
            variant="ghost"
            size="icon"
            class={cn('h-8 w-8', showHistory() && 'bg-muted')}
            onClick={() => {
              setShowHistory((prev) => !prev);
              void assistant.refreshConversations();
            }}
            aria-label={t('assistant.history')}
            aria-expanded={showHistory() ? 'true' : 'false'}
            title={t('assistant.history')}
          >
            <Clock class="h-4 w-4" />
          </Button>
          <Button
            type="button"
            variant="ghost"
            size="icon"
            class="h-8 w-8"
            disabled={assistant.sending || assistant.messages.length === 0}
            onClick={() => {
              assistant.clearMessages();
              setOpenProcessIds({});
              setShowHistory(false);
            }}
            aria-label={t('assistant.newChat')}
            title={t('assistant.newChat')}
          >
            <Plus class="h-4 w-4" />
          </Button>
          <Button
            type="button"
            variant="ghost"
            size="icon"
            class="h-8 w-8"
            disabled={assistant.sending || assistant.messages.length === 0}
            onClick={() => {
              assistant.clearMessages();
              setOpenProcessIds({});
              setShowHistory(false);
            }}
            aria-label={t('assistant.clear')}
            title={t('assistant.clear')}
          >
            <Trash2 class="h-4 w-4" />
          </Button>
          <Button
            type="button"
            variant="ghost"
            size="icon"
            class="h-8 w-8"
            onClick={props.onClose}
            aria-label={t('assistant.close')}
            title={t('assistant.close')}
          >
            <X class="h-4 w-4" />
          </Button>
        </div>
      </div>

      <Show when={showHistory()}>
        <div class="max-h-64 min-h-0 shrink-0 overflow-y-auto border-b border-border/70 bg-muted/20 px-2 py-2">
          <Show
            when={assistant.conversations.length > 0}
            fallback={
              <div class="px-2 py-4 text-center text-xs text-muted-foreground">
                {t('assistant.historyEmpty')}
              </div>
            }
          >
            <For each={assistant.conversations}>
              {(item) => (
                <div
                  class={cn(
                    'group flex items-center gap-1 rounded-lg px-2 py-1.5 text-xs transition-colors hover:bg-muted',
                    assistant.conversationId === item.id && 'bg-muted'
                  )}
                >
                  <button
                    type="button"
                    class="min-w-0 flex-1 text-left disabled:opacity-60"
                    disabled={assistant.sending || assistant.loadingConversation}
                    onClick={() => {
                      void assistant.loadConversation(item.id).then(() => {
                        setOpenProcessIds({});
                        setShowHistory(false);
                      });
                    }}
                  >
                    <div class="truncate font-medium text-foreground">
                      {item.title || t('assistant.untitledConversation')}
                    </div>
                    <div class="flex items-center gap-1.5 text-[11px] text-muted-foreground">
                      <span>{formatConversationTime(item.updatedAt)}</span>
                      <Show when={item.messageCount > 0}>
                        <span>·</span>
                        <span>{t('assistant.messageCount', { count: String(item.messageCount) })}</span>
                      </Show>
                    </div>
                  </button>
                  <button
                    type="button"
                    class="rounded p-1 text-muted-foreground opacity-0 transition-opacity group-hover:opacity-100 hover:text-destructive focus-visible:opacity-100 disabled:opacity-40"
                    disabled={assistant.sending}
                    onClick={() => {
                      void assistant.deleteConversation(item.id);
                    }}
                    aria-label={t('assistant.deleteConversation')}
                    title={t('assistant.deleteConversation')}
                  >
                    <Trash2 class="h-3.5 w-3.5" />
                  </button>
                </div>
              )}
            </For>
          </Show>
        </div>
      </Show>

      <div class="relative min-h-0 flex-1">
        <Show when={assistant.loadingConversation}>
          <div class="absolute inset-0 z-10 flex items-center justify-center bg-background/60">
            <LoaderCircle class="h-5 w-5 animate-spin text-muted-foreground" />
          </div>
        </Show>
      <div ref={(el) => { listRef = el; }} class="h-full min-h-0 space-y-4 overflow-y-auto px-4 py-4">
        <Show
          when={assistant.messages.length > 0}
          fallback={
            <div class="flex h-full flex-col items-center justify-center gap-3 text-center">
              <div class="flex h-12 w-12 items-center justify-center rounded-full bg-primary/10 text-primary">
                <Sparkles class="h-6 w-6" />
              </div>
              <div class="space-y-1">
                <div class="text-sm font-medium">{t('assistant.emptyTitle')}</div>
                <div class="text-xs text-muted-foreground">{t('assistant.emptyHint')}</div>
              </div>
              <div class="flex w-full max-w-xs flex-col gap-2">
                <For each={suggestions()}>
                  {(suggestion) => (
                    <button
                      type="button"
                      class="rounded-lg border border-border/70 bg-background/70 px-3 py-2 text-left text-xs text-muted-foreground transition-colors hover:bg-muted hover:text-foreground"
                      onClick={() => applySuggestion(suggestion)}
                    >
                      {suggestion}
                    </button>
                  )}
                </For>
              </div>
            </div>
          }
        >
          <For each={assistant.messages}>{(message) => renderMessage(message)}</For>
        </Show>
      </div>
      </div>

      <div class="border-t border-border/70 px-4 py-3">
        <Show when={assistant.error && assistant.messages.length === 0}>
          <div class="mb-2 text-xs text-destructive">{assistant.error}</div>
        </Show>
        <Show when={uploads().length > 0 || uploadingCount() > 0 || recording()}>
          <div class="mb-2 flex flex-wrap items-center gap-1.5">
            <For each={uploads()}>
              {(item) => (
                <div class="relative flex max-w-[180px] items-center gap-1.5 rounded-lg border border-border/70 bg-muted/30 py-1 pr-6 pl-1.5 text-[11px]">
                  <Show
                    when={item.kind === 'image' && item.url}
                    fallback={
                      <Show
                        when={item.kind === 'audio'}
                        fallback={<Paperclip class="h-3 w-3 shrink-0 text-muted-foreground" />}
                      >
                        <Mic class="h-3 w-3 shrink-0 text-muted-foreground" />
                      </Show>
                    }
                  >
                    <img
                      src={item.url}
                      alt={item.name || item.id}
                      class="h-7 w-7 rounded object-cover"
                    />
                  </Show>
                  <span class="truncate text-foreground/80">{item.name || item.title || item.id}</span>
                  <button
                    type="button"
                    class="absolute top-1/2 right-1 -translate-y-1/2 rounded-full p-0.5 text-muted-foreground transition-colors hover:bg-muted hover:text-foreground"
                    onClick={() => removeUpload(item.id)}
                    aria-label={t('assistant.removeAttachment')}
                    title={t('assistant.removeAttachment')}
                  >
                    <X class="h-3 w-3" />
                  </button>
                </div>
              )}
            </For>
            <Show when={uploadingCount() > 0}>
              <div class="flex items-center gap-1 text-[11px] text-muted-foreground">
                <LoaderCircle class="h-3 w-3 animate-spin" />
                <span>{t('assistant.uploading')}</span>
              </div>
            </Show>
            <Show when={recording()}>
              <div class="flex items-center gap-1 text-[11px] text-destructive">
                <span class="h-1.5 w-1.5 animate-pulse rounded-full bg-destructive" />
                <span>{t('assistant.recording')}</span>
              </div>
            </Show>
          </div>
        </Show>
        <input
          ref={(el) => { fileInputRef = el; }}
          type="file"
          multiple
          class="hidden"
          accept="image/*,audio/*,.pdf,.txt,.md,.json,.epub,.zip,.cbz,.cbr"
          onChange={(e) => {
            const files = Array.from(e.currentTarget.files ?? []);
            e.currentTarget.value = '';
            void uploadFiles(files);
          }}
        />
        <div class="flex items-end gap-2 rounded-2xl border border-border/80 bg-background p-2 shadow-sm transition-shadow focus-within:border-primary/40 focus-within:ring-2 focus-within:ring-primary/10">
          <div class="flex shrink-0 items-center gap-0.5">
            <Button
              type="button"
              variant="ghost"
              size="icon"
              class="h-8 w-8 rounded-full"
              disabled={assistant.sending || uploads().length >= MAX_ATTACHMENTS}
              onClick={() => fileInputRef?.click()}
              aria-label={t('assistant.upload')}
              title={t('assistant.upload')}
            >
              <Paperclip class="h-4 w-4" />
            </Button>
            <Button
              type="button"
              variant="ghost"
              size="icon"
              class={cn(
                'h-8 w-8 rounded-full',
                recording() && 'bg-destructive/10 text-destructive hover:bg-destructive/15'
              )}
              disabled={assistant.sending || (!recording() && uploads().length >= MAX_ATTACHMENTS)}
              onClick={toggleRecording}
              aria-label={recording() ? t('assistant.recordStop') : t('assistant.recordStart')}
              title={recording() ? t('assistant.recordStop') : t('assistant.recordStart')}
            >
              <Show when={recording()} fallback={<Mic class="h-4 w-4" />}>
                <Square class="h-3.5 w-3.5" />
              </Show>
            </Button>
          </div>
          <textarea
            ref={(el) => {
              textareaRef = el;
              queueMicrotask(() => el.focus());
            }}
            rows={2}
            value={input()}
            placeholder={t('assistant.inputPlaceholder')}
            class="min-h-[40px] flex-1 resize-none border-0 bg-transparent px-2 py-1.5 text-sm placeholder:text-muted-foreground focus-visible:outline-hidden"
            onInput={(e) => setInput(e.currentTarget.value)}
            onKeyDown={onKeyDown}
          />
          <Show
            when={!assistant.sending}
            fallback={
              <Button
                type="button"
                variant="ghost"
                size="sm"
                class="h-8 shrink-0 rounded-full px-3"
                onClick={() => assistant.cancel()}
              >
                {t('common.cancel')}
              </Button>
            }
          >
            <Button
              type="button"
              size="icon"
              class="h-8 w-8 shrink-0 rounded-full"
              disabled={(input().trim().length === 0 && uploads().length === 0) || uploadingCount() > 0}
              onClick={() => { void send(); }}
              aria-label={t('assistant.send')}
              title={t('assistant.send')}
            >
              <SendHorizontal class="h-4 w-4" />
            </Button>
          </Show>
        </div>
        <Show when={uploadError()}>
          <div class="mt-1.5 text-xs text-destructive">{uploadError()}</div>
        </Show>
        <div class="mt-2 text-center text-[11px] text-muted-foreground">{t('assistant.disclaimer')}</div>
      </div>
    </div>
  );
}

export function AssistantPanel() {
  const assistant = useAssistant();
  const { t } = useLanguage();
  const isDesktop = useMediaQuery('(min-width: 1024px)');

  return (
    <>
      <Show when={assistant.open && assistant.available && isDesktop()}>
        <aside
          aria-label={t('assistant.title')}
          class="fixed right-0 bottom-0 z-40 flex w-[420px] max-w-[92vw] flex-col border-l border-border bg-background shadow-xl"
          style={{ top: 'var(--app-header-height, 56px)' }}
        >
          <AssistantPanelBody onClose={() => assistant.closePanel()} />
        </aside>
      </Show>
      <Show when={assistant.open && assistant.available && !isDesktop()}>
        <Sheet
          open={true}
          onOpenChange={(next: boolean) => {
            if (!next) assistant.closePanel();
          }}
        >
          <SheetContent
            side="right"
            class="flex w-full max-w-md flex-col gap-0 p-0"
            showCloseButton={false}
          >
            <AssistantPanelBody onClose={() => assistant.closePanel()} />
          </SheetContent>
        </Sheet>
      </Show>
    </>
  );
}
