import { createSignal, onSettled, Show } from 'solid-js';
import { useLanguage } from '@/contexts/LanguageContext';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card';
import { Switch } from '@/components/ui/switch';
import { Label } from '@/components/ui/label';
import { SystemSettingsApi, type SystemSetting } from '@/lib/services/system-settings-api';
import { useToast } from '@/hooks/use-toast';

export function StartupTaskSettings() {
  const { t } = useLanguage();
  const { success, error: toastError } = useToast();
  const [loading, setLoading] = createSignal(true);
  const [saving, setSaving] = createSignal(false);
  const [enableInitialScan, setEnableInitialScan] = createSignal(false);
  const [enableInitialDbCheck, setEnableInitialDbCheck] = createSignal(false);
  const [enableInitialPluginScan, setEnableInitialPluginScan] = createSignal(true);

  const loadSettings = async () => {
    setLoading(true);
    try {
      const settings = await SystemSettingsApi.getAllSettings();
      const scanSetting = settings.find((s: SystemSetting) => s.key === 'ENABLE_INITIAL_SCAN');
      const dbCheckSetting = settings.find((s: SystemSetting) => s.key === 'ENABLE_INITIAL_DB_CHECK');
      const pluginScanSetting = settings.find((s: SystemSetting) => s.key === 'ENABLE_INITIAL_PLUGIN_SCAN');

      setEnableInitialScan(scanSetting?.value === 'true');
      setEnableInitialDbCheck(dbCheckSetting?.value === 'true');
      setEnableInitialPluginScan(pluginScanSetting?.value !== 'false');
    } catch (e) {
      console.error('Failed to load startup settings:', e);
    } finally {
      setLoading(false);
    }
  };

  onSettled(() => {
    void loadSettings();
  });

  const handleToggleScan = async (checked: boolean) => {
    setSaving(true);
    try {
      await SystemSettingsApi.updateSetting('ENABLE_INITIAL_SCAN', checked ? 'true' : 'false');
      setEnableInitialScan(checked);
      success(t('settings.cronManagement.startupSettings.saveSuccess'));
    } catch (e) {
      console.error('Failed to update setting:', e);
      toastError(t('settings.cronManagement.startupSettings.saveFailed'));
    } finally {
      setSaving(false);
    }
  };

  const handleToggleDbCheck = async (checked: boolean) => {
    setSaving(true);
    try {
      await SystemSettingsApi.updateSetting('ENABLE_INITIAL_DB_CHECK', checked ? 'true' : 'false');
      setEnableInitialDbCheck(checked);
      success(t('settings.cronManagement.startupSettings.saveSuccess'));
    } catch (e) {
      console.error('Failed to update setting:', e);
      toastError(t('settings.cronManagement.startupSettings.saveFailed'));
    } finally {
      setSaving(false);
    }
  };

  const handleTogglePluginScan = async (checked: boolean) => {
    setSaving(true);
    try {
      await SystemSettingsApi.updateSetting('ENABLE_INITIAL_PLUGIN_SCAN', checked ? 'true' : 'false');
      setEnableInitialPluginScan(checked);
      success(t('settings.cronManagement.startupSettings.saveSuccess'));
    } catch (e) {
      console.error('Failed to update setting:', e);
      toastError(t('settings.cronManagement.startupSettings.saveFailed'));
    } finally {
      setSaving(false);
    }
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
      <Card>
        <CardHeader>
          <CardTitle class="text-base">{t('settings.cronManagement.startupSettings.title')}</CardTitle>
          <CardDescription>{t('settings.cronManagement.startupSettings.description')}</CardDescription>
        </CardHeader>
        <CardContent class="space-y-6">
          <div class="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
            <div class="space-y-0.5 min-w-0">
              <Label for="enableInitialScan" class="text-base">
                {t('settings.cronManagement.startupSettings.enableInitialScan')}
              </Label>
              <p class="text-sm text-muted-foreground">
                {t('settings.cronManagement.startupSettings.enableInitialScanDesc')}
              </p>
            </div>
            <Switch
              id="enableInitialScan"
              checked={enableInitialScan()}
              onCheckedChange={handleToggleScan}
              disabled={saving()}
            />
          </div>

          <div class="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
            <div class="space-y-0.5 min-w-0">
              <Label for="enableInitialDbCheck" class="text-base">
                {t('settings.cronManagement.startupSettings.enableInitialDbCheck')}
              </Label>
              <p class="text-sm text-muted-foreground">
                {t('settings.cronManagement.startupSettings.enableInitialDbCheckDesc')}
              </p>
            </div>
            <Switch
              id="enableInitialDbCheck"
              checked={enableInitialDbCheck()}
              onCheckedChange={handleToggleDbCheck}
              disabled={saving()}
            />
          </div>

          <div class="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
            <div class="space-y-0.5 min-w-0">
              <Label for="enableInitialPluginScan" class="text-base">
                {t('settings.cronManagement.startupSettings.enableInitialPluginScan')}
              </Label>
              <p class="text-sm text-muted-foreground">
                {t('settings.cronManagement.startupSettings.enableInitialPluginScanDesc')}
              </p>
            </div>
            <Switch
              id="enableInitialPluginScan"
              checked={enableInitialPluginScan()}
              onCheckedChange={handleTogglePluginScan}
              disabled={saving()}
            />
          </div>
        </CardContent>
      </Card>
    </Show>
  );
}
