import { createSignal } from 'solid-js';
import { TaskList } from '@/components/tasks/TaskList';
import { ListTodo, RefreshCw } from '@lucide/solid';
import { useLanguage } from '@/contexts/LanguageContext';
import { Button } from '@/components/ui/button';
import { SettingsPageWrapper } from '@/components/settings/SettingsPageWrapper';

export default function SettingsTasksPage() {
  const { t } = useLanguage();
  const [refreshKey, setRefreshKey] = createSignal(0);

  const handleRefresh = () => {
    setRefreshKey(prev => prev + 1);
  };

  const actions = (
    <>
      <Button
        variant="outline"
        size="icon"
        onClick={handleRefresh}
        class="sm:hidden shrink-0"
        aria-label={t('common.refresh')}
        title={t('common.refresh')}
      >
        <RefreshCw class="w-4 h-4" />
      </Button>
      <Button
        variant="outline"
        onClick={handleRefresh}
        class="hidden sm:inline-flex items-center space-x-2 shrink-0"
      >
        <RefreshCw class="w-4 h-4" />
        <span>{t('common.refresh')}</span>
      </Button>
    </>
  );

  return (
    <SettingsPageWrapper
      title={t('settings.tasks')}
      description={t('settings.tasksDescription')}
      icon={<ListTodo class="w-5 h-5" />}
      requireAuth
      requireAdmin
      actions={actions}
    >
      <TaskList refreshToken={refreshKey()} />
    </SettingsPageWrapper>
  );
}
