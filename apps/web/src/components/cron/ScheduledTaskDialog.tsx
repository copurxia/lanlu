import { createSignal, createTrackedEffect, Show, For } from 'solid-js';
import { CheckCircle, XCircle, ChevronDown } from '@lucide/solid';
import { useLanguage } from '@/contexts/LanguageContext';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Textarea } from '@/components/ui/textarea';
import { Switch } from '@/components/ui/switch';
import { Badge } from '@/components/ui/badge';
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
  DialogBody,
} from '@/components/ui/dialog';
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@/components/ui/select';
import {
  Collapsible,
  CollapsibleContent,
  CollapsibleTrigger,
} from '@/components/ui/collapsible';
import { CronService, ScheduledTaskInput, CronValidationResult, CronTaskTypeOption } from '@/lib/services/cron-service';
import { useToast } from '@/hooks/use-toast';

interface ScheduledTaskDialogProps {
  open: boolean;
  taskId: number | null;
  onClose: () => void;
  onSaved: () => void;
}

export function ScheduledTaskDialog(props: ScheduledTaskDialogProps) {
  const { t } = useLanguage();
  const { success, error: toastError } = useToast();
  const [loading, setLoading] = createSignal(false);
  const [saving, setSaving] = createSignal(false);
  const [validating, setValidating] = createSignal(false);
  const [validation, setValidation] = createSignal<CronValidationResult | null>(null);
  const [presetsOpen, setPresetsOpen] = createSignal(false);

  const [name, setName] = createSignal('');
  const [cronExpression, setCronExpression] = createSignal('');
  const [taskType, setTaskType] = createSignal('');
  const [taskTypeSelect, setTaskTypeSelect] = createSignal('');
  const [customTaskType, setCustomTaskType] = createSignal('');
  const [taskTypes, setTaskTypes] = createSignal<CronTaskTypeOption[]>(CronService.TASK_TYPES);
  const [taskParameters, setTaskParameters] = createSignal('');
  const [enabled, setEnabled] = createSignal(true);
  const [priority, setPriority] = createSignal(50);
  const [timeoutSeconds, setTimeoutSeconds] = createSignal(3600);

  const isEditing = () => props.taskId !== null;

  const resetForm = () => {
    setName('');
    setCronExpression('');
    setTaskType('');
    setTaskTypeSelect('');
    setCustomTaskType('');
    setTaskParameters('');
    setEnabled(true);
    setPriority(50);
    setTimeoutSeconds(3600);
    setValidation(null);
  };

  const loadTask = async (id: number) => {
    setLoading(true);
    try {
      const task = await CronService.getTask(id);
      if (task) {
        setName(task.name);
        setCronExpression(task.cronExpression);
        setTaskType(task.taskType);
        const params = task.taskParameters;
        if (typeof params === 'object' && params !== null) {
          setTaskParameters(JSON.stringify(params, null, 2));
        } else {
          setTaskParameters(params || '');
        }
        setEnabled(task.enabled);
        setPriority(task.priority);
        setTimeoutSeconds(task.timeoutSeconds);
      }
    } catch (e) {
      console.error('Failed to load task:', e);
    } finally {
      setLoading(false);
    }
  };

  createTrackedEffect(() => {
    const open = props.open;
    const id = props.taskId;
    if (!open) return;
    if (id !== null) {
      void loadTask(id);
    } else {
      resetForm();
    }
  });

  createTrackedEffect(() => {
    if (!props.open) return;
    let cancelled = false;
    (async () => {
      const types = await CronService.getTaskTypes();
      if (!cancelled) setTaskTypes(types);
    })();
    return () => {
      cancelled = true;
    };
  });

  createTrackedEffect(() => {
    if (!props.open) return;
    const types = taskTypes();
    const type = taskType();
    const known = types.some((item) => item.value === type);
    if (type && !known) {
      setTaskTypeSelect(CronService.CUSTOM_TASK_TYPE_VALUE);
      setCustomTaskType(type);
    } else {
      setTaskTypeSelect(type);
      setCustomTaskType('');
    }
  });

  const handleValidate = async () => {
    if (!cronExpression().trim()) return;
    setValidating(true);
    try {
      const result = await CronService.validateExpression(cronExpression());
      setValidation(result);
    } catch (e) {
      console.error('Failed to validate expression:', e);
    } finally {
      setValidating(false);
    }
  };

  const handlePresetSelect = (value: string) => {
    setCronExpression(value);
    setValidation(null);
    setPresetsOpen(false);
  };

  const handleSave = async () => {
    const finalTaskType =
      taskTypeSelect() === CronService.CUSTOM_TASK_TYPE_VALUE ? customTaskType().trim() : taskType();
    if (!name().trim() || !cronExpression().trim() || !finalTaskType) {
      toastError(t('common.required'));
      return;
    }

    setSaving(true);
    try {
      const input: ScheduledTaskInput = {
        name: name().trim(),
        cronExpression: cronExpression().trim(),
        taskType: finalTaskType,
        taskParameters: taskParameters().trim() || undefined,
        enabled: enabled(),
        priority: priority(),
        timeoutSeconds: timeoutSeconds(),
      };

      const id = props.taskId;
      if (isEditing() && id !== null) {
        const result = await CronService.updateTask(id, input);
        if (result.success) {
          success(t('settings.cronManagement.updateSuccess'));
          props.onSaved();
        } else {
          toastError(result.error || t('settings.cronManagement.updateFailed'));
        }
      } else {
        const result = await CronService.createTask(input);
        if (result.success) {
          success(t('settings.cronManagement.createSuccess'));
          props.onSaved();
        } else {
          toastError(result.error || t('settings.cronManagement.createFailed'));
        }
      }
    } catch (e) {
      console.error('Failed to save task:', e);
      toastError(
        isEditing()
          ? t('settings.cronManagement.updateFailed')
          : t('settings.cronManagement.createFailed')
      );
    } finally {
      setSaving(false);
    }
  };

  const getTaskTypeLabel = (type: string) => {
    const key = 'settings.cronManagement.taskTypes.' + type;
    const translated = t(key);
    return translated !== key ? translated : type;
  };

  const getTaskTypeDesc = (type: string) => {
    const key = 'settings.cronManagement.taskTypes.' + type + 'Desc';
    const translated = t(key);
    return translated !== key ? translated : '';
  };

  const selectedTaskTypeLabel = () => {
    const type =
      taskTypeSelect() === CronService.CUSTOM_TASK_TYPE_VALUE ? customTaskType().trim() : taskType();
    return type ? getTaskTypeLabel(type) : '';
  };

  const handleTaskTypeSelect = (value: string) => {
    setTaskTypeSelect(value);
    if (value === CronService.CUSTOM_TASK_TYPE_VALUE) {
      const initial = customTaskType() || taskType();
      setCustomTaskType(initial);
      setTaskType(initial);
    } else {
      setTaskType(value);
      setCustomTaskType('');
    }
  };

  const handleFormatParams = () => {
    const raw = taskParameters().trim();
    if (!raw) return;
    try {
      const parsed = JSON.parse(raw);
      setTaskParameters(JSON.stringify(parsed, null, 2));
    } catch (e) {
      toastError(e instanceof Error ? e.message : t('settings.cronManagement.taskParametersInvalidJson'));
    }
  };

  return (
    <Dialog open={props.open} onOpenChange={props.onClose}>
      <DialogContent size="md">
        <DialogHeader>
          <DialogTitle>
            {isEditing() ? t('settings.cronManagement.editTask') : t('settings.cronManagement.createTask')}
          </DialogTitle>
          <DialogDescription>
            {t('settings.cronManagement.description')}
          </DialogDescription>
        </DialogHeader>

        <DialogBody>
          <Show
            when={!loading()}
            fallback={
              <div class="py-8 text-center text-muted-foreground">
                {t('common.loading')}
              </div>
            }
          >
            <div class="space-y-4">
              <div class="space-y-2">
                <Label for="name">{t('settings.cronManagement.taskName')} *</Label>
                <Input
                  id="name"
                  value={name()}
                  onChange={(e: any) => setName(e.target.value)}
                  placeholder={t('settings.cronManagement.taskNamePlaceholder')}
                />
              </div>

              <div class="space-y-2">
                <Label for="taskType">{t('settings.cronManagement.taskType')} *</Label>
                <Select value={taskTypeSelect()} onValueChange={handleTaskTypeSelect}>
                  <SelectTrigger>
                    <SelectValue placeholder={t('settings.cronManagement.taskTypePlaceholder')}>
                      {selectedTaskTypeLabel() || undefined}
                    </SelectValue>
                  </SelectTrigger>
                  <SelectContent>
                    <For each={taskTypes()}>
                      {(type) => (
                        <SelectItem value={type.value}>
                          <div>
                            <div>{getTaskTypeLabel(type.value)}</div>
                            <div class="text-xs text-muted-foreground">{getTaskTypeDesc(type.value)}</div>
                          </div>
                        </SelectItem>
                      )}
                    </For>
                    <SelectItem value={CronService.CUSTOM_TASK_TYPE_VALUE}>
                      <div>
                        <div>{t('settings.cronManagement.taskTypes.custom')}</div>
                        <div class="text-xs text-muted-foreground">{t('settings.cronManagement.taskTypes.customDesc')}</div>
                      </div>
                    </SelectItem>
                  </SelectContent>
                </Select>
                <Show when={taskTypeSelect() === CronService.CUSTOM_TASK_TYPE_VALUE}>
                  <Input
                    value={customTaskType()}
                    onChange={(e: any) => {
                      setCustomTaskType(e.target.value);
                      setTaskType(e.target.value);
                    }}
                    placeholder={t('settings.cronManagement.taskTypeCustomPlaceholder')}
                  />
                </Show>
              </div>

              <div class="space-y-2">
                <Label for="cronExpression">{t('settings.cronManagement.cronExpression')} *</Label>
                <div class="flex flex-col gap-2 sm:flex-row">
                  <Input
                    id="cronExpression"
                    value={cronExpression()}
                    onChange={(e: any) => {
                      setCronExpression(e.target.value);
                      setValidation(null);
                    }}
                    placeholder={t('settings.cronManagement.cronExpressionPlaceholder')}
                    class="flex-1"
                  />
                  <Button
                    type="button"
                    variant="outline"
                    onClick={handleValidate}
                    disabled={validating() || !cronExpression().trim()}
                    class="w-full sm:w-auto"
                  >
                    {validating() ? '...' : t('settings.cronManagement.validateExpression')}
                  </Button>
                </div>
                <p class="text-xs text-muted-foreground">{t('settings.cronManagement.cronExpressionHelp')}</p>

                <Show when={validation()}>
                  {(validationAccessor) => {
                    const v = () => validationAccessor();
                    return (
                      <div class={'p-2 rounded text-sm ' + (v().valid ? 'bg-green-50 dark:bg-green-950' : 'bg-red-50 dark:bg-red-950')}>
                        <div class="flex items-center gap-2">
                          {v().valid ? (
                            <CheckCircle class="w-4 h-4 text-green-500" />
                          ) : (
                            <XCircle class="w-4 h-4 text-red-500" />
                          )}
                          <span>
                            {v().valid
                              ? t('settings.cronManagement.expressionValid')
                              : t('settings.cronManagement.expressionInvalid') + ': ' + v().error}
                          </span>
                        </div>
                        <Show when={v().valid && v().nextRuns.length > 0}>
                          <div class="mt-2">
                            <p class="text-xs text-muted-foreground mb-1">{t('settings.cronManagement.nextRunTimes')}:</p>
                            <div class="space-y-0.5">
                              <For each={v().nextRuns.slice(0, 3)}>
                                {(time) => <div class="text-xs">{time}</div>}
                              </For>
                            </div>
                          </div>
                        </Show>
                      </div>
                    );
                  }}
                </Show>

                <Collapsible open={presetsOpen()} onOpenChange={setPresetsOpen}>
                  <CollapsibleTrigger asChild>
                    <Button variant="ghost" size="sm" class="w-full justify-between">
                      {t('settings.cronManagement.cronPresets')}
                      <ChevronDown class={'w-4 h-4 transition-transform ' + (presetsOpen() ? 'rotate-180' : '')} />
                    </Button>
                  </CollapsibleTrigger>
                  <CollapsibleContent class="pt-2">
                    <div class="flex flex-wrap gap-2">
                      <For each={CronService.CRON_PRESETS}>
                        {(preset) => (
                          <Badge
                            variant="outline"
                            class="cursor-pointer hover:bg-accent"
                            onClick={() => handlePresetSelect(preset.value)}
                          >
                            {preset.label} ({preset.value})
                          </Badge>
                        )}
                      </For>
                    </div>
                  </CollapsibleContent>
                </Collapsible>
              </div>

              <div class="space-y-2">
                <div class="flex items-center justify-between gap-2">
                  <Label for="taskParameters">{t('settings.cronManagement.taskParameters')}</Label>
                  <Button type="button" variant="ghost" size="sm" onClick={handleFormatParams}>
                    {t('settings.cronManagement.formatJson')}
                  </Button>
                </div>
                <Textarea
                  id="taskParameters"
                  value={taskParameters()}
                  onChange={(e: any) => setTaskParameters(e.target.value)}
                  placeholder={t('settings.cronManagement.taskParametersPlaceholder')}
                  rows={6}
                />
              </div>

              <div class="space-y-2">
                <Label for="priority">{t('settings.cronManagement.priority')}</Label>
                <Input
                  id="priority"
                  type="number"
                  min={1}
                  max={100}
                  value={priority()}
                  onChange={(e: any) => setPriority(parseInt(e.target.value) || 50)}
                />
                <p class="text-xs text-muted-foreground">{t('settings.cronManagement.priorityHelp')}</p>
              </div>

              <div class="space-y-2">
                <Label for="timeoutSeconds">{t('settings.cronManagement.timeoutSeconds')}</Label>
                <Input
                  id="timeoutSeconds"
                  type="number"
                  min={60}
                  max={86400}
                  value={timeoutSeconds()}
                  onChange={(e: any) => setTimeoutSeconds(parseInt(e.target.value) || 3600)}
                />
                <p class="text-xs text-muted-foreground">{t('settings.cronManagement.timeoutSecondsHelp')}</p>
              </div>

              <div class="flex items-center justify-between">
                <Label for="enabled">{t('settings.cronManagement.enabled')}</Label>
                <Switch
                  id="enabled"
                  checked={enabled()}
                  onCheckedChange={setEnabled}
                />
              </div>
            </div>
          </Show>
        </DialogBody>

        <DialogFooter>
          <Button variant="outline" onClick={props.onClose} disabled={saving()}>
            {t('common.cancel')}
          </Button>
          <Button onClick={handleSave} disabled={saving() || loading()}>
            {saving() ? t('common.saving') : t('common.save')}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
