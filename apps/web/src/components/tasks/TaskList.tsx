import { createMemo, createSignal, createTrackedEffect, For, Show } from 'solid-js';
import { Task } from '@/types/task';
import { TaskPoolService } from '@/lib/services/taskpool-service';
import { Badge } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Progress } from '@/components/ui/progress';
import { Tabs, TabsList, TabsTrigger } from '@/components/ui/tabs';
import { Spinner } from '@/components/ui/spinner';
import { Pagination } from '@/components/ui/pagination';
import { useNavigate, useLocation } from '@solidjs/router';
import {
  Play,
  Square,
  Clock,
  CheckCircle,
  XCircle,
  PauseCircle,
  RefreshCw,
  ListTodo,
} from '@lucide/solid';
import { useLanguage } from '@/contexts/LanguageContext';
import { useConfirmContext } from '@/contexts/ConfirmProvider';
import { useToast } from '@/hooks/use-toast';

const ALLOWED_FILTERS = ['all', 'pending', 'running', 'waiting', 'completed', 'failed'] as const;
type AllowedFilter = (typeof ALLOWED_FILTERS)[number];

const LOG_PREVIEW_RECENT_LINES = 80;
const LOG_PREVIEW_LAST_LINE_MAX = 160;

type TranslateFn = (
  key: string,
  options?: Record<string, string | number | boolean | null | undefined>
) => string;

function normalizeFilter(value: string | null): AllowedFilter {
  if (!value) return 'all';
  return (ALLOWED_FILTERS as readonly string[]).includes(value) ? (value as AllowedFilter) : 'all';
}

function normalizePageIndex(value: string | null): number {
  if (!value) return 0;
  const parsed = Number.parseInt(value, 10);
  if (!Number.isFinite(parsed) || parsed < 1) return 0;
  return parsed - 1;
}

function formatTimestamp(value?: string): string {
  if (!value) return '-';
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return '-';
  return date.toLocaleString();
}

function readTaskParamText(params: Record<string, unknown> | null, key: string): string | undefined {
  if (!params) return undefined;
  const value = params[key];
  if (typeof value === 'string') return value;
  if (typeof value === 'number' && Number.isFinite(value)) return String(value);
  return undefined;
}

function readTaskParamNumber(params: Record<string, unknown> | null, key: string): number | undefined {
  if (!params) return undefined;
  const value = params[key];
  if (typeof value === 'number' && Number.isFinite(value)) return value;
  if (typeof value === 'string' && value.trim() !== '') {
    const parsed = Number(value);
    if (Number.isFinite(parsed)) return parsed;
  }
  return undefined;
}

function getStatusIcon(status: string) {
  switch (status.toLowerCase()) {
    case 'pending':
      return <Clock class="w-4 h-4" />;
    case 'running':
      return <RefreshCw class="w-4 h-4 animate-spin" />;
    case 'waiting':
      return <PauseCircle class="w-4 h-4" />;
    case 'completed':
      return <CheckCircle class="w-4 h-4" />;
    case 'failed':
      return <XCircle class="w-4 h-4" />;
    case 'stopped':
      return <PauseCircle class="w-4 h-4" />;
    default:
      return <Clock class="w-4 h-4" />;
  }
}

function deriveLogModel(message: string): {
  full: string;
  preview: string;
  lastLine: string;
  hiddenLineCount: number;
  isTruncated: boolean;
} {
  const full = message || '';
  if (!full) {
    return { full: '', preview: '', lastLine: '', hiddenLineCount: 0, isTruncated: false };
  }

  const lines = full.split('\n');
  const recentLines = lines.slice(-LOG_PREVIEW_RECENT_LINES);
  const hiddenLineCount = Math.max(0, lines.length - recentLines.length);
  const preview = recentLines.join('\n').trim();
  const lastLineRaw = [...lines].reverse().find((line) => line.trim().length > 0) ?? lines[lines.length - 1] ?? '';
  const lastLine =
    lastLineRaw.length > LOG_PREVIEW_LAST_LINE_MAX
      ? lastLineRaw.slice(0, LOG_PREVIEW_LAST_LINE_MAX) + '…'
      : lastLineRaw;

  return {
    full,
    preview,
    lastLine,
    hiddenLineCount,
    isTruncated: hiddenLineCount > 0,
  };
}

function prettyPrintResult(result: string): string {
  if (!result) return '';
  try {
    return JSON.stringify(JSON.parse(result), null, 2);
  } catch {
    return result;
  }
}

interface TaskCardProps {
  task: Task;
  t: TranslateFn;
  onCancelTask: (taskId: number) => void;
  onRetryTask: (taskId: number) => void;
}

function TaskCard(props: TaskCardProps) {
  const task = () => props.task;
  const [logExpanded, setLogExpanded] = createSignal(false);

  createTrackedEffect(() => {
    const taskId = task().id;
    if (taskId !== undefined) setLogExpanded(false);
  });

  const logModel = createMemo(() => deriveLogModel(task().message || ''));
  const formattedCreatedAt = createMemo(() => formatTimestamp(task().createdAt));
  const formattedStartedAt = createMemo(() => formatTimestamp(task().startedAt));
  const formattedCompletedAt = createMemo(() => formatTimestamp(task().completedAt));
  const formattedTimeoutAt = createMemo(() => formatTimestamp(task().timeoutAt));
  const formattedResult = createMemo(() => prettyPrintResult(task().result));

  const taskParams = createMemo(() => {
    if (!['upload', 'asset_upload', 'upload_process', 'asset_upload_process', 'download_url'].includes(task().taskType)) {
      return null;
    }
    return TaskPoolService.parseTaskParameters(task().parameters);
  });
  const taskUrl = () => readTaskParamText(taskParams(), 'url');
  const taskFilename = () => readTaskParamText(taskParams(), 'filename');
  const taskFileSize = () => readTaskParamNumber(taskParams(), 'filesize');
  const taskTotalChunks = () => readTaskParamNumber(taskParams(), 'total_chunks');
  const taskChunkSize = () => readTaskParamNumber(taskParams(), 'chunk_size');
  const taskTitle = () => readTaskParamText(taskParams(), 'title');
  const taskTags = () => readTaskParamText(taskParams(), 'tags');
  const taskSummary = () => readTaskParamText(taskParams(), 'summary');
  const taskCategory = () =>
    readTaskParamText(taskParams(), 'category_id') ?? readTaskParamText(taskParams(), 'categoryId');

  const statusAction = () => {
    switch (task().status.toLowerCase()) {
      case 'pending':
      case 'running':
      case 'waiting':
        return (
          <Button
            size="sm"
            variant="outline"
            onClick={() => props.onCancelTask(task().id)}
            class="flex items-center space-x-1 text-red-600 hover:text-red-700"
          >
            <Square class="w-3 h-3" />
            <span>{props.t('settings.taskManagement.cancel')}</span>
          </Button>
        );
      case 'failed':
      case 'stopped':
        return (
          <Button
            size="sm"
            variant="outline"
            onClick={() => props.onRetryTask(task().id)}
            class="flex items-center space-x-1 text-blue-600 hover:text-blue-700"
          >
            <Play class="w-3 h-3" />
            <span>{props.t('settings.taskManagement.retry')}</span>
          </Button>
        );
      default:
        return null;
    }
  };

  return (
    <Card class="w-full">
      <CardHeader class="pb-3">
        <div class="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
          <div class="flex items-center gap-2 min-w-0">
            <CardTitle class="text-base truncate min-w-0">{task().name}</CardTitle>
            <Badge class={TaskPoolService.getStatusColor(task().status)} variant="secondary">
              <div class="flex items-center gap-1 whitespace-nowrap">
                {getStatusIcon(task().status)}
                <span>{TaskPoolService.getStatusLabel(task().status, props.t)}</span>
              </div>
            </Badge>
            <Show when={task().phase}>
              <Badge variant="outline" class="whitespace-nowrap">
                {task().phase}
              </Badge>
            </Show>
          </div>
          <div class="flex flex-wrap items-center gap-2 sm:justify-end">
            <Badge variant="outline" class="font-mono text-xs whitespace-nowrap">
              Job #{task().id}
            </Badge>
            <Badge class={TaskPoolService.getPriorityColor(task().priority)} title={'P' + task().priority}>
              P{task().priority}
            </Badge>
            <Badge class={TaskPoolService.getTaskTypeColor(task().taskType)} variant="secondary">
              {TaskPoolService.getTaskTypeLabel(task().taskType)}
            </Badge>
            <Show when={task().triggerSource}>
              <Badge variant="outline" class="whitespace-nowrap">
                {TaskPoolService.getTriggerSourceLabel(task().triggerSource)}
              </Badge>
            </Show>
            {statusAction()}
          </div>
        </div>
        <Show when={task().groupId}>
          <div class="mt-2">
            <Badge variant="secondary" class="text-xs">
              Group: {task().groupId}
            </Badge>
          </div>
        </Show>
      </CardHeader>
      <CardContent class="space-y-3">
        <div class="space-y-2">
          <div class="flex items-center justify-between text-sm">
            <span>{props.t('settings.taskManagement.progress')}</span>
            <span>{task().progress}%</span>
          </div>
          <Progress value={task().progress} class="w-full" />
        </div>

        <Show when={!!task().message}>
          <div class="text-sm text-muted-foreground">
            <strong>{props.t('settings.taskManagement.latestLog')}:</strong> {logModel().lastLine}
            <Show when={task().waitingReason}>
              <div class="mt-1 text-xs">
                Waiting: {task().waitingReason}
              </div>
            </Show>
            <div class="mt-1 p-2 bg-gray-50 dark:bg-gray-800 rounded text-xs max-h-28 overflow-y-auto whitespace-pre-wrap">
              {logExpanded() ? logModel().full : logModel().preview}
            </div>
            <Show when={logModel().isTruncated}>
              <div class="mt-2">
                <Button
                  size="sm"
                  variant="ghost"
                  class="h-6 px-2 text-xs"
                  onClick={() => setLogExpanded((prev) => !prev)}
                >
                  {logExpanded()
                    ? props.t('common.collapse')
                    : props.t('common.expand') + ' (' + logModel().hiddenLineCount + ' lines hidden)'}
                </Button>
              </div>
            </Show>
          </div>
        </Show>

        <div class="grid grid-cols-1 md:grid-cols-3 gap-4 text-sm text-muted-foreground">
          <div>
            <strong>{props.t('settings.taskManagement.createdAt')}:</strong>
            <br />
            {formattedCreatedAt()}
          </div>
          <Show when={task().startedAt}>
            <div>
              <strong>{props.t('settings.taskManagement.startedAt')}:</strong>
              <br />
              {formattedStartedAt()}
            </div>
          </Show>
          <Show when={task().completedAt}>
            <div>
              <strong>{props.t('settings.taskManagement.completedAt')}:</strong>
              <br />
              {formattedCompletedAt()}
            </div>
          </Show>
          <Show when={task().timeoutAt}>
            <div class="md:col-span-3">
              <strong>{props.t('settings.taskManagement.timeoutAt')}:</strong>
              <br />
              {formattedTimeoutAt()}
            </div>
          </Show>
        </div>

        <Show when={task().pluginNamespace}>
          <div class="text-sm">
            <strong>{props.t('settings.taskManagement.plugin')}:</strong> {task().pluginNamespace}
          </div>
        </Show>

        <Show when={(task().status === 'completed' || task().status === 'failed') && task().result}>
          <div class="text-sm">
            <strong>{props.t('settings.taskManagement.result')}:</strong>
            <div class="mt-1 p-2 bg-gray-50 dark:bg-gray-800 rounded text-xs max-h-20 overflow-y-auto overflow-x-auto whitespace-pre-wrap font-mono">
              {formattedResult()}
            </div>
          </div>
        </Show>

        <Show when={taskParams()}>
          <div class="text-sm border-t pt-3">
            <strong>{props.t('settings.taskManagement.taskDetails')}:</strong>
            <div class="mt-2 grid grid-cols-1 md:grid-cols-2 gap-2 text-xs">
              <Show when={taskUrl()}>
                <div class="md:col-span-2 break-all">
                  <strong>{props.t('settings.taskManagement.url')}:</strong> {taskUrl()}
                </div>
              </Show>
              <Show when={taskFilename()}>
                <div class="md:col-span-2">
                  <strong>{props.t('settings.taskManagement.filename')}:</strong> {taskFilename()}
                </div>
              </Show>
              <Show when={taskFileSize() !== undefined}>
                <div>
                  <strong>{props.t('settings.taskManagement.fileSize')}:</strong> {TaskPoolService.formatFileSize(taskFileSize()!)}
                </div>
              </Show>
              <Show when={taskTotalChunks() !== undefined}>
                <div>
                  <strong>{props.t('settings.taskManagement.chunkCount')}:</strong> {taskTotalChunks()}
                </div>
              </Show>
              <Show when={taskChunkSize() !== undefined}>
                <div>
                  <strong>{props.t('settings.taskManagement.chunkSize')}:</strong> {TaskPoolService.formatFileSize(taskChunkSize()!)}
                </div>
              </Show>
              <Show when={taskTitle() && taskTitle() !== taskFilename()}>
                <div class="md:col-span-2">
                  <strong>{props.t('settings.taskManagement.title')}:</strong> {taskTitle()}
                </div>
              </Show>
              <Show when={taskTags()}>
                <div class="md:col-span-2">
                  <strong>{props.t('settings.taskManagement.tags')}:</strong> {taskTags()}
                </div>
              </Show>
              <Show when={taskSummary()}>
                <div class="md:col-span-2">
                  <strong>{props.t('settings.taskManagement.summary')}:</strong> {taskSummary()}
                </div>
              </Show>
              <Show when={taskCategory()}>
                <div class="md:col-span-2">
                  <strong>{props.t('settings.taskManagement.category')}:</strong> {taskCategory()}
                </div>
              </Show>
            </div>
          </div>
        </Show>
      </CardContent>
    </Card>
  );
}

interface TaskListProps {
  class?: string;
  refreshToken?: number;
}

export function TaskList(props: TaskListProps) {
  const { t } = useLanguage();
  const { confirm } = useConfirmContext();
  const { success: showSuccess } = useToast();
  const navigate = useNavigate();
  const location = useLocation();
  const searchParams = () => new URLSearchParams(location.search);
  const [tasks, setTasks] = createSignal<Task[]>([]);
  const [loading, setLoading] = createSignal(true);
  const [refreshing, setRefreshing] = createSignal(false);
  const [updating, setUpdating] = createSignal(false);
  const [error, setError] = createSignal<string | null>(null);
  let hasLoadedOnceRef = false;
  let previousStreamStateRef: { filter: AllowedFilter; page: number; refreshKey: string } | null = null;
  const [localRefreshKey, setLocalRefreshKey] = createSignal(0);

  const [pageSize] = createSignal(10);
  const [totalPages, setTotalPages] = createSignal(0);
  const [total, setTotal] = createSignal(0);
  const [totalAll, setTotalAll] = createSignal<number | null>(null);
  const currentPage = createMemo(() => normalizePageIndex(searchParams().get('page')));
  const activeFilter = createMemo(() => normalizeFilter(searchParams().get('tab')));
  const refreshKey = createMemo(() => (props.refreshToken ?? 0) + ':' + localRefreshKey());

  const updateUrl = (nextFilter: AllowedFilter, nextPageIndex: number) => {
    const params = new URLSearchParams(searchParams().toString());
    params.set('tab', nextFilter);
    params.set('page', String(nextPageIndex + 1));

    const nextQuery = params.toString();
    const currentQuery = searchParams().toString();
    if (nextQuery === currentQuery) return;

    navigate(location.pathname + '?' + nextQuery, { replace: true, scroll: false });
  };

  createTrackedEffect(() => {
    const filter = activeFilter();
    const page = currentPage();
    const key = refreshKey();
    const previousStreamState = previousStreamStateRef;
    const isInitialLoad = !hasLoadedOnceRef;
    const isQueryChange =
      previousStreamState !== null &&
      (previousStreamState.filter !== filter || previousStreamState.page !== page);
    const isManualRefresh =
      previousStreamState !== null && !isQueryChange && previousStreamState.refreshKey !== key;
    previousStreamStateRef = { filter, page, refreshKey: key };

    setError(null);
    if (isInitialLoad) {
      setLoading(true);
    } else if (isManualRefresh) {
      setRefreshing(true);
    } else if (isQueryChange) {
      setUpdating(true);
    }

    let closed = false;
    const unsubscribe = TaskPoolService.subscribeTaskList(
      {
        page: page + 1,
        pageSize: pageSize(),
        status: filter !== 'all' ? filter : undefined,
      },
      {
        onTasks: (result) => {
          if (closed) return;

          hasLoadedOnceRef = true;
          setError(null);
          setTasks(Array.isArray(result.tasks) ? result.tasks : []);
          setTotal(typeof result.total === 'number' ? result.total : 0);
          setTotalAll(typeof result.totalAll === 'number' ? result.totalAll : null);
          setTotalPages(typeof result.totalPages === 'number' ? result.totalPages : 0);
          setLoading(false);
          setRefreshing(false);
          setUpdating(false);

          if (result.totalPages > 0 && page > result.totalPages - 1) {
            updateUrl(filter, result.totalPages - 1);
            return;
          }

          if (result.totalPages === 0 && page !== 0) {
            updateUrl(filter, 0);
          }
        },
        onError: (streamError) => {
          if (closed) return;
          console.warn('Task list stream error:', streamError);

          if (!hasLoadedOnceRef) {
            setError(streamError.message || 'Failed to connect task stream');
            setLoading(false);
            setRefreshing(false);
            setUpdating(false);
          }
        },
      }
    );

    return () => {
      closed = true;
      unsubscribe();
    };
  });

  const handleRefresh = () => {
    setLocalRefreshKey((prev) => prev + 1);
  };

  const handleCancelTask = async (taskId: number) => {
    const confirmed = await confirm({
      title: t('settings.taskManagement.confirmCancel'),
      description: '',
      confirmText: t('common.yes'),
      cancelText: t('common.no'),
      variant: 'destructive',
    });

    if (!confirmed) return;

    try {
      const ok = await TaskPoolService.cancelTask(taskId);
      if (ok) {
        handleRefresh();
        showSuccess(t('settings.taskManagement.canceled'));
      } else {
        setError(t('settings.taskManagement.failedToCancel'));
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : t('settings.taskManagement.failedToCancel'));
    }
  };

  const handleRetryTask = async (taskId: number) => {
    try {
      const result = await TaskPoolService.retryTask(taskId);
      if (result.success) {
        handleRefresh();
      } else {
        setError(t('settings.taskManagement.failedToRetry'));
      }
    } catch (err) {
      setError(err instanceof Error ? err.message : t('settings.taskManagement.failedToRetry'));
    }
  };

  const handleFilterChange = (value: string) => {
    const nextFilter = normalizeFilter(value);
    if (nextFilter === activeFilter() && currentPage() === 0) return;
    setUpdating(true);
    updateUrl(nextFilter, 0);
  };

  const handlePageChange = (page: number) => {
    if (page === currentPage()) return;
    setUpdating(true);
    updateUrl(activeFilter(), page);
  };

  return (
    <Show
      when={!(loading() && tasks().length === 0)}
      fallback={
        <div class="flex items-center justify-center py-8">
          <Spinner size="lg" />
          <span class="ml-2">{t('common.loading')}</span>
        </div>
      }
    >
      <div class={'space-y-6 ' + (props.class ?? '')}>
        <Show when={error()}>
          <div class="bg-red-50 border border-red-200 text-red-700 px-4 py-3 rounded-md">
            <p class="text-sm">{error()}</p>
          </div>
        </Show>

        <div class="flex items-center justify-between gap-3">
          <Tabs value={activeFilter()} onValueChange={handleFilterChange} class="flex-1 min-w-0">
            <TabsList class="flex w-full justify-start overflow-x-auto">
              <TabsTrigger value="all" class="flex items-center gap-2 flex-none px-2 sm:px-3">
                <span class="whitespace-nowrap">{t('settings.taskManagement.all')}</span>
                <Badge variant="secondary" class="text-xs px-1.5 py-0.5 min-w-5 h-5 flex items-center justify-center">
                  {totalAll() ?? total()}
                </Badge>
              </TabsTrigger>
              <TabsTrigger value="pending" class="flex items-center gap-2 flex-none px-2 sm:px-3">
                <Clock class="w-4 h-4 shrink-0" />
                <span class="whitespace-nowrap">{t('settings.taskManagement.pending')}</span>
              </TabsTrigger>
              <TabsTrigger value="running" class="flex items-center gap-2 flex-none px-2 sm:px-3">
                <RefreshCw class="w-4 h-4 shrink-0" />
                <span class="whitespace-nowrap">{t('settings.taskManagement.running')}</span>
              </TabsTrigger>
              <TabsTrigger value="waiting" class="flex items-center gap-2 flex-none px-2 sm:px-3">
                <PauseCircle class="w-4 h-4 shrink-0" />
                <span class="whitespace-nowrap">等待中</span>
              </TabsTrigger>
              <TabsTrigger value="completed" class="flex items-center gap-2 flex-none px-2 sm:px-3">
                <CheckCircle class="w-4 h-4 shrink-0" />
                <span class="whitespace-nowrap">{t('settings.taskManagement.completed')}</span>
              </TabsTrigger>
              <TabsTrigger value="failed" class="flex items-center gap-2 flex-none px-2 sm:px-3">
                <XCircle class="w-4 h-4 shrink-0" />
                <span class="whitespace-nowrap">{t('settings.taskManagement.failed')}</span>
              </TabsTrigger>
            </TabsList>
          </Tabs>

          <Show when={updating() || refreshing()}>
            <div class="shrink-0 flex items-center text-muted-foreground">
              <Spinner size="sm" />
            </div>
          </Show>
        </div>

        <Show
          when={tasks().length > 0}
          fallback={
            <Card>
              <CardContent class="py-12">
                <div class="text-center">
                  <ListTodo class="w-12 h-12 text-muted-foreground mx-auto mb-4" />
                  <h3 class="text-lg font-semibold text-muted-foreground mb-2">
                    {t('settings.taskManagement.noTasks')}
                  </h3>
                  <p class="text-sm text-muted-foreground">
                    {activeFilter() === 'all'
                      ? t('settings.taskManagement.noTasksAll')
                      : t('settings.taskManagement.noTasksFiltered')}
                  </p>
                </div>
              </CardContent>
            </Card>
          }
        >
          <div class="space-y-4">
            <For each={tasks()}>
              {(task) => (
                <TaskCard
                  task={task}
                  t={t as TranslateFn}
                  onCancelTask={handleCancelTask}
                  onRetryTask={handleRetryTask}
                />
              )}
            </For>
          </div>
        </Show>

        <Show when={totalPages() > 0}>
          <div class="flex items-center justify-between">
            <p class="text-sm text-muted-foreground">
              {t('settings.taskManagement.totalTasks', { count: total() })}
            </p>
            <Pagination currentPage={currentPage()} totalPages={totalPages()} onPageChange={handlePageChange} />
          </div>
        </Show>
      </div>
    </Show>
  );
}
