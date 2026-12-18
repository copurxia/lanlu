import { createEffect, createSignal, onSettled, Show, For } from 'solid-js';
import { Play, Pencil, Trash2, ToggleLeft, ToggleRight, Clock, CheckCircle, XCircle } from '@lucide/solid';
import { useLanguage } from '@/contexts/LanguageContext';
import { Card, CardContent } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Badge } from '@/components/ui/badge';
import { CronService, ScheduledTask } from '@/lib/services/cron-service';
import { useToast } from '@/hooks/use-toast';
import {
  AlertDialog,
  AlertDialogAction,
  AlertDialogCancel,
  AlertDialogContent,
  AlertDialogDescription,
  AlertDialogFooter,
  AlertDialogHeader,
  AlertDialogTitle,
} from '@/components/ui/alert-dialog';

interface ScheduledTaskListProps {
  onEdit: (taskId: number) => void;
  onRefresh: () => void;
  refreshToken?: number;
}

export function ScheduledTaskList(props: ScheduledTaskListProps) {
  const { t } = useLanguage();
  const { success, error: toastError } = useToast();
  const [tasks, setTasks] = createSignal<ScheduledTask[]>([]);
  const [loading, setLoading] = createSignal(true);
  const [deleteTaskId, setDeleteTaskId] = createSignal<number | null>(null);

  const fetchTasks = async () => {
    setLoading(true);
    try {
      const result = await CronService.getTasks(1, 100);
      setTasks(result.tasks);
    } catch (e) {
      console.error('Failed to fetch scheduled tasks:', e);
    } finally {
      setLoading(false);
    }
  };

  let lastRefreshToken = props.refreshToken;

  onSettled(() => {
    void fetchTasks();
  });

  createEffect(
    () => props.refreshToken,
    (token) => {
      if (token === lastRefreshToken) return;
      lastRefreshToken = token;
      void fetchTasks();
    }
  );

  const handleTrigger = async (taskId: number) => {
    const result = await CronService.triggerTask(taskId);
    if (result) {
      success(t('settings.cronManagement.triggerSuccess'));
      void fetchTasks();
    } else {
      toastError(t('settings.cronManagement.triggerFailed'));
    }
  };

  const handleToggleEnabled = async (task: ScheduledTask) => {
    let result: boolean;
    if (task.enabled) {
      result = await CronService.disableTask(task.id);
      if (result) {
        success(t('settings.cronManagement.disableSuccess'));
      }
    } else {
      result = await CronService.enableTask(task.id);
      if (result) {
        success(t('settings.cronManagement.enableSuccess'));
      }
    }
    if (result) {
      void fetchTasks();
      props.onRefresh();
    } else {
      toastError(t('settings.cronManagement.toggleFailed'));
    }
  };

  const handleDelete = async () => {
    const id = deleteTaskId();
    if (id === null) return;
    const result = await CronService.deleteTask(id);
    if (result) {
      success(t('settings.cronManagement.deleteSuccess'));
      void fetchTasks();
      props.onRefresh();
    } else {
      toastError(t('settings.cronManagement.deleteFailed'));
    }
    setDeleteTaskId(null);
  };

  const formatDateTime = (dateStr: string) => {
    if (!dateStr) return t('settings.cronManagement.neverRun');
    try {
      const date = new Date(dateStr);
      return date.toLocaleString();
    } catch {
      return dateStr;
    }
  };

  const getTaskTypeLabel = (taskType: string) => {
    const key = 'settings.cronManagement.taskTypes.' + taskType;
    const translated = t(key);
    return translated !== key ? translated : CronService.getTaskTypeLabel(taskType);
  };

  return (
    <Show
      when={!loading()}
      fallback={
        <Card>
          <CardContent class="py-8 text-center text-muted-foreground">
            {t('common.loading')}
          </CardContent>
        </Card>
      }
    >
      <Show
        when={tasks().length > 0}
        fallback={
          <Card>
            <CardContent class="py-8 text-center">
              <Clock class="w-12 h-12 mx-auto mb-4 text-muted-foreground" />
              <p class="text-muted-foreground">{t('settings.cronManagement.noScheduledTasks')}</p>
              <p class="text-sm text-muted-foreground mt-1">{t('settings.cronManagement.noScheduledTasksHint')}</p>
            </CardContent>
          </Card>
        }
      >
        <div class="space-y-3">
          <For each={tasks()}>
            {(task) => (
              <Card>
                <CardContent class="py-4">
                  <div class="flex flex-col gap-3 sm:flex-row sm:items-start sm:justify-between sm:gap-4">
                    <div class="flex-1 min-w-0">
                      <div class="flex flex-wrap items-center gap-2 mb-2">
                        <h3 class="font-medium truncate max-w-full">{task.name}</h3>
                        <Badge variant={task.enabled ? 'default' : 'secondary'}>
                          {task.enabled ? t('settings.cronManagement.enabled') : t('settings.cronManagement.disabled')}
                        </Badge>
                        <Badge variant="outline" class={CronService.getTaskTypeColor(task.taskType)}>
                          {getTaskTypeLabel(task.taskType)}
                        </Badge>
                      </div>

                      <div class="grid grid-cols-1 sm:grid-cols-2 md:grid-cols-4 gap-x-4 gap-y-1 text-sm">
                        <div>
                          <span class="text-muted-foreground">{t('settings.cronManagement.cronExpression')}: </span>
                          <code class="bg-muted px-1 rounded text-xs font-mono break-all whitespace-pre-wrap">
                            {task.cronExpression}
                          </code>
                        </div>
                        <div>
                          <span class="text-muted-foreground">{t('settings.cronManagement.priority')}: </span>
                          <span>{task.priority}</span>
                        </div>
                        <div>
                          <span class="text-muted-foreground">{t('settings.cronManagement.runCount')}: </span>
                          <span>{task.runCount}</span>
                        </div>
                        <div class="flex flex-wrap items-center gap-1 min-w-0">
                          <span class="text-muted-foreground">{t('settings.cronManagement.lastRunAt')}: </span>
                          {task.lastRunAt ? (
                            <>
                              <span class="text-xs wrap-break-word">{formatDateTime(task.lastRunAt)}</span>
                              {task.lastRunSuccess ? (
                                <CheckCircle class="w-3 h-3 text-green-500" />
                              ) : (
                                <XCircle class="w-3 h-3 text-red-500" />
                              )}
                            </>
                          ) : (
                            <span class="text-xs">{t('settings.cronManagement.neverRun')}</span>
                          )}
                        </div>
                      </div>

                      {task.nextRunAt && task.enabled && (
                        <div class="mt-2 text-sm">
                          <span class="text-muted-foreground">{t('settings.cronManagement.nextRunAt')}: </span>
                          <span class="text-primary">{formatDateTime(task.nextRunAt)}</span>
                        </div>
                      )}
                    </div>

                    <div class="flex items-center gap-1 self-end sm:self-auto shrink-0">
                      <Button
                        variant="ghost"
                        size="icon"
                        onClick={() => handleTrigger(task.id)}
                        title={t('settings.cronManagement.trigger')}
                      >
                        <Play class="w-4 h-4" />
                      </Button>
                      <Button
                        variant="ghost"
                        size="icon"
                        onClick={() => handleToggleEnabled(task)}
                        title={task.enabled ? t('settings.cronManagement.disable') : t('settings.cronManagement.enable')}
                      >
                        {task.enabled ? (
                          <ToggleRight class="w-4 h-4 text-green-500" />
                        ) : (
                          <ToggleLeft class="w-4 h-4 text-muted-foreground" />
                        )}
                      </Button>
                      <Button
                        variant="ghost"
                        size="icon"
                        onClick={() => props.onEdit(task.id)}
                        title={t('common.edit')}
                      >
                        <Pencil class="w-4 h-4" />
                      </Button>
                      <Button
                        variant="ghost"
                        size="icon"
                        onClick={() => setDeleteTaskId(task.id)}
                        title={t('common.delete')}
                      >
                        <Trash2 class="w-4 h-4 text-destructive" />
                      </Button>
                    </div>
                  </div>
                </CardContent>
              </Card>
            )}
          </For>
        </div>

        <AlertDialog open={deleteTaskId() !== null} onOpenChange={() => setDeleteTaskId(null)}>
          <AlertDialogContent>
            <AlertDialogHeader>
              <AlertDialogTitle>{t('settings.cronManagement.deleteTask')}</AlertDialogTitle>
              <AlertDialogDescription>
                {t('settings.cronManagement.deleteTaskConfirm')}
              </AlertDialogDescription>
            </AlertDialogHeader>
            <AlertDialogFooter>
              <AlertDialogCancel>{t('common.cancel')}</AlertDialogCancel>
              <AlertDialogAction onClick={handleDelete}>{t('common.delete')}</AlertDialogAction>
            </AlertDialogFooter>
          </AlertDialogContent>
        </AlertDialog>
      </Show>
    </Show>
  );
}
