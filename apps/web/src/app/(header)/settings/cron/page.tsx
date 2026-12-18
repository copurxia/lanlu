import { createSignal, createTrackedEffect, Show } from 'solid-js';
import { Clock, RefreshCw, Plus, Play, Square } from '@lucide/solid';
import { useLanguage } from '@/contexts/LanguageContext';
import { useAuth } from '@/contexts/AuthContext';
import { Card, CardHeader, CardTitle } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Badge } from '@/components/ui/badge';
import { Tabs, TabsContent, TabsList, TabsTrigger } from '@/components/ui/tabs';
import { CronService, CronServiceStatus } from '@/lib/services/cron-service';
import { ScheduledTaskList } from '@/components/cron/ScheduledTaskList';
import { ScheduledTaskDialog } from '@/components/cron/ScheduledTaskDialog';
import { StartupTaskSettings } from '@/components/cron/StartupTaskSettings';
import { SettingsPageWrapper } from '@/components/settings/SettingsPageWrapper';
import { useToast } from '@/hooks/use-toast';

export default function SettingsCronPage() {
  const { t } = useLanguage();
  const auth = useAuth();
  const { success, error: toastError } = useToast();
  const [refreshKey, setRefreshKey] = createSignal(0);
  const [status, setStatus] = createSignal<CronServiceStatus | null>(null);
  const [dialogOpen, setDialogOpen] = createSignal(false);
  const [editingTaskId, setEditingTaskId] = createSignal<number | null>(null);

  const isAdmin = () => auth.isAuthenticated && auth.user?.isAdmin === true;

  createTrackedEffect(() => {
    if (!isAdmin()) return;
    refreshKey();
    CronService.getStatus()
      .then((next) => setStatus(next))
      .catch((e) => console.error('Failed to fetch cron service status:', e));
  });

  const handleRefresh = () => {
    setRefreshKey(prev => prev + 1);
  };

  const handleStartService = async () => {
    const result = await CronService.start();
    if (result) {
      success(t('settings.cronManagement.serviceRunning'));
      handleRefresh();
    } else {
      toastError(t('common.error'));
    }
  };

  const handleStopService = async () => {
    const result = await CronService.stop();
    if (result) {
      success(t('settings.cronManagement.serviceStopped'));
      handleRefresh();
    } else {
      toastError(t('common.error'));
    }
  };

  const handleCreateTask = () => {
    setEditingTaskId(null);
    setDialogOpen(true);
  };

  const handleEditTask = (taskId: number) => {
    setEditingTaskId(taskId);
    setDialogOpen(true);
  };

  const handleDialogClose = () => {
    setDialogOpen(false);
    setEditingTaskId(null);
  };

  const handleTaskSaved = () => {
    handleDialogClose();
    handleRefresh();
  };

  const actions = (
    <div class="flex items-center gap-2">
      <Button
        variant="outline"
        size="icon"
        onClick={handleRefresh}
        class="sm:hidden"
        aria-label={t('common.refresh')}
        title={t('common.refresh')}
      >
        <RefreshCw class="w-4 h-4" />
      </Button>
      <Button
        size="icon"
        onClick={handleCreateTask}
        class="sm:hidden"
        aria-label={t('settings.cronManagement.createTask')}
        title={t('settings.cronManagement.createTask')}
      >
        <Plus class="w-4 h-4" />
      </Button>
      <Button variant="outline" onClick={handleRefresh} class="hidden sm:inline-flex">
        <RefreshCw class="w-4 h-4 mr-2" />
        {t('common.refresh')}
      </Button>
      <Button onClick={handleCreateTask} class="hidden sm:inline-flex">
        <Plus class="w-4 h-4 mr-2" />
        {t('settings.cronManagement.createTask')}
      </Button>
    </div>
  );

  return (
    <SettingsPageWrapper
      title={t('settings.cronManagement.title')}
      description={t('settings.cronManagement.description')}
      icon={<Clock class="w-5 h-5" />}
      requireAuth
      requireAdmin
      actions={actions}
    >
      {/* Service Status Card */}
      <Card>
        <CardHeader class="pb-4">
          {/* Row 1: title + badge */}
          <div class="flex items-center gap-2">
            <CardTitle class="text-base">{t('settings.cronManagement.serviceStatus')}</CardTitle>
            <Show
              when={status()?.running}
              fallback={
                <Badge variant="secondary" class="whitespace-nowrap">
                  {t('settings.cronManagement.serviceStopped')}
                </Badge>
              }
            >
              <Badge variant="default" class="bg-green-500 whitespace-nowrap">
                {t('settings.cronManagement.serviceRunning')}
              </Badge>
            </Show>
          </div>

          {/* Row 2: action + stats */}
          <div class="flex items-center justify-between gap-3">
            <Show
              when={status()?.running}
              fallback={
                <Button variant="outline" size="sm" onClick={handleStartService} class="whitespace-nowrap">
                  <Play class="w-4 h-4 mr-1" />
                  {t('settings.cronManagement.startService')}
                </Button>
              }
            >
              <Button variant="outline" size="sm" onClick={handleStopService} class="whitespace-nowrap">
                <Square class="w-4 h-4 mr-1" />
                {t('settings.cronManagement.stopService')}
              </Button>
            </Show>

            <div class="grid grid-cols-2 gap-4 text-sm">
              <div class="text-right">
                <span class="text-muted-foreground">{t('settings.cronManagement.totalTasks')}: </span>
                <span class="font-medium">{status()?.totalTasks ?? 0}</span>
              </div>
              <div class="text-right">
                <span class="text-muted-foreground">{t('settings.cronManagement.enabledTasks')}: </span>
                <span class="font-medium">{status()?.enabledTasks ?? 0}</span>
              </div>
            </div>
          </div>
        </CardHeader>
      </Card>

      {/* Tabs for Scheduled Tasks and Startup Settings */}
      <Tabs defaultValue="scheduled" class="w-full">
        <TabsList class="w-full justify-start overflow-x-auto">
          <TabsTrigger value="scheduled" class="flex-1 sm:flex-none">
            {t('settings.cronManagement.scheduledTasks')}
          </TabsTrigger>
          <TabsTrigger value="startup" class="flex-1 sm:flex-none">
            {t('settings.cronManagement.startupTasks')}
          </TabsTrigger>
        </TabsList>

        <TabsContent value="scheduled" class="mt-4">
          <ScheduledTaskList
            refreshToken={refreshKey()}
            onEdit={handleEditTask}
            onRefresh={handleRefresh}
          />
        </TabsContent>

        <TabsContent value="startup" class="mt-4">
          <StartupTaskSettings />
        </TabsContent>
      </Tabs>

      {/* Create/Edit Dialog */}
      <ScheduledTaskDialog
        open={dialogOpen()}
        taskId={editingTaskId()}
        onClose={handleDialogClose}
        onSaved={handleTaskSaved}
      />
    </SettingsPageWrapper>
  );
}
