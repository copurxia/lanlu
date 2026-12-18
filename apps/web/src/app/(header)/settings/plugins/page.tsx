import { createSignal, For, onSettled, Show } from 'solid-js';
import { PluginCard } from '@/components/settings/PluginCard';
import { logger } from '@/lib/utils/logger';
import { PluginConfigDialog } from '@/components/settings/PluginConfigDialog';
import { PluginInstallDialog } from '@/components/settings/PluginInstallDialog';
import { SettingsPageWrapper } from '@/components/settings/SettingsPageWrapper';
import { PluginService, Plugin, PluginCheckUpdateResult } from '@/lib/services/plugin-service';
import { Button } from '@/components/ui/button';
import { Spinner } from '@/components/ui/spinner';
import { Tabs, TabsList, TabsTrigger } from '@/components/ui/tabs';
import { Package, Download, Search } from '@lucide/solid';
import { useLanguage } from '@/contexts/LanguageContext';
import { useConfirmContext } from '@/contexts/ConfirmProvider';
import { useToast } from '@/hooks/use-toast';
import { extractApiError } from '@/lib/utils/api-utils';

const TYPE_ORDER = ['metadata', 'download', 'login', 'script', 'source'];

export default function SettingsPluginsPage() {
  const { t } = useLanguage();
  const { confirm } = useConfirmContext();
  const { success, error: showError } = useToast();

  const [plugins, setPlugins] = createSignal<Plugin[]>([]);
  const [loading, setLoading] = createSignal(true);
  const [selectedPlugin, setSelectedPlugin] = createSignal<Plugin | null>(null);
  const [configDialogOpen, setConfigDialogOpen] = createSignal(false);
  const [installDialogOpen, setInstallDialogOpen] = createSignal(false);
  const [checkingAllUpdates, setCheckingAllUpdates] = createSignal(false);
  const [activeType, setActiveType] = createSignal('all');
  const [checkResults, setCheckResults] = createSignal<Record<string, PluginCheckUpdateResult | null>>({});
  const [checkingNamespaces, setCheckingNamespaces] = createSignal<Record<string, boolean>>({});

  const fetchPlugins = async () => {
    try {
      setLoading(true);
      const pluginsData = await PluginService.getAllPlugins();
      setPlugins(pluginsData);
    } catch (error) {
      logger.apiError('fetch plugins', error);
      logger.operationFailed('settings.loadPluginsError', error);
      setPlugins([]);
    } finally {
      setLoading(false);
    }
  };

  onSettled(() => {
    if (typeof window !== 'undefined') {
      void fetchPlugins();
    }
  });

  const handleTogglePluginStatus = async (namespace: string, enabled: boolean) => {
    try {
      await PluginService.togglePluginStatus(namespace, enabled);
      await fetchPlugins();
    } catch (error) {
      logger.operationFailed('toggle plugin status', error);
      logger.operationFailed('settings.toggleStatusError', error);
    }
  };

  const handleOpenConfig = (plugin: Plugin) => {
    setSelectedPlugin(plugin);
    setConfigDialogOpen(true);
  };

  const handleConfigSaved = async () => {
    await fetchPlugins();
  };

  const handleCheckAllUpdates = async () => {
    const checkablePlugins = plugins().filter((plugin) => plugin.update_url?.trim());

    if (checkablePlugins.length === 0) {
      showError(t('settings.pluginNoCheckablePlugins'));
      return;
    }

    const checkingState = Object.fromEntries(checkablePlugins.map((plugin) => [plugin.namespace, true]));

    try {
      setCheckingAllUpdates(true);
      setCheckingNamespaces((prev) => ({ ...prev, ...checkingState }));

      const results = await Promise.allSettled(
        checkablePlugins.map(async (plugin) => ({
          namespace: plugin.namespace,
          result: await PluginService.checkUpdate(plugin.namespace),
        }))
      );

      const nextResults: Record<string, PluginCheckUpdateResult | null> = {};
      let hasUpdateCount = 0;
      let upToDateCount = 0;
      let failedCount = 0;

      results.forEach((item, index) => {
        const plugin = checkablePlugins[index];

        if (item.status === 'fulfilled') {
          nextResults[item.value.namespace] = item.value.result;
          if (item.value.result?.has_update) {
            hasUpdateCount += 1;
          } else {
            upToDateCount += 1;
          }
        } else {
          nextResults[plugin.namespace] = null;
          failedCount += 1;
          logger.operationFailed(`check plugin update: ${plugin.namespace}`, item.reason);
        }
      });

      setCheckResults((prev) => ({ ...prev, ...nextResults }));

      const summary = t('settings.pluginCheckUpdateSummary', {
        updates: hasUpdateCount,
        latest: upToDateCount,
        failed: failedCount,
      });

      if (failedCount > 0) {
        showError(summary);
      } else {
        success(summary);
      }
    } finally {
      setCheckingAllUpdates(false);
      setCheckingNamespaces((prev) => {
        const next = { ...prev };
        checkablePlugins.forEach((plugin) => {
          next[plugin.namespace] = false;
        });
        return next;
      });
    }
  };

  const handleDeletePlugin = async (plugin: Plugin) => {
    const confirmed = await confirm({
      title: t('settings.pluginDelete'),
      description: t('settings.pluginDeleteConfirm', { name: plugin.name }),
      confirmText: t('common.delete'),
      cancelText: t('common.cancel'),
      variant: 'destructive',
    });

    if (!confirmed) return;

    try {
      await PluginService.deletePlugin(plugin.namespace);
      success(t('settings.pluginDeleteSuccess'));
      await fetchPlugins();
    } catch (e) {
      showError(extractApiError(e, t('settings.pluginDeleteFailed')));
    }
  };

  const handleUpdatePlugin = async (plugin: Plugin) => {
    try {
      await PluginService.updatePlugin(plugin.namespace);
      success(t('settings.pluginUpdateSuccess'));
      await fetchPlugins();
    } catch (e) {
      const msg = extractApiError(e, t('settings.pluginUpdateFailed'));

      // If backend refused downgrade/invalid without force, offer a force retry.
      if (typeof msg === 'string' && msg.toLowerCase().includes('without force')) {
        const confirmed = await confirm({
          title: t('settings.pluginForceUpdate'),
          description: msg,
          confirmText: t('common.confirm'),
          cancelText: t('common.cancel'),
          variant: 'destructive',
        });
        if (!confirmed) return;

        try {
          await PluginService.updatePlugin(plugin.namespace, { force: true });
          success(t('settings.pluginUpdateSuccess'));
          await fetchPlugins();
          return;
        } catch (e2) {
          showError(extractApiError(e2, t('settings.pluginUpdateFailed')));
          return;
        }
      }

      showError(msg);
    }
  };

  const handleCheckUpdatePlugin = async (plugin: Plugin) => {
    const ns = plugin.namespace;
    try {
      setCheckingNamespaces((prev) => ({ ...prev, [ns]: true }));
      const r = await PluginService.checkUpdate(ns);
      setCheckResults((prev) => ({ ...prev, [ns]: r }));

      if (r?.has_update) {
        success(
          t('settings.pluginUpdateAvailable', {
            old: r.old_version || plugin.version,
            new: r.new_version || '',
          })
        );
      } else {
        success(t('settings.pluginUpToDate'));
      }
    } catch (e) {
      showError(extractApiError(e, t('settings.pluginCheckUpdateFailed')));
    } finally {
      setCheckingNamespaces((prev) => ({ ...prev, [ns]: false }));
    }
  };

  const handleInstallSuccess = async () => {
    success(t('settings.pluginInstallSuccess'));
    await fetchPlugins();
  };

  const availableTypes = () =>
    Array.from(
      new Set(
        plugins()
          .map((p) => (p?.plugin_type ?? '').toString().trim().toLowerCase())
          .filter((x) => x.length > 0)
      )
    ).sort((a, b) => {
      const aIndex = TYPE_ORDER.indexOf(a);
      const bIndex = TYPE_ORDER.indexOf(b);
      if (aIndex === -1 && bIndex === -1) return a.localeCompare(b);
      if (aIndex === -1) return 1;
      if (bIndex === -1) return -1;
      return aIndex - bIndex;
    });

  const filteredPlugins = () =>
    activeType() === 'all'
      ? plugins()
      : plugins().filter((p) => (p?.plugin_type ?? '').toString().trim().toLowerCase() === activeType());

  const getPluginTypeColor = (type: string) => {
    switch (type.toLowerCase()) {
      case 'metadata':
        return 'bg-blue-100 text-blue-800 dark:bg-blue-900 dark:text-blue-200';
      case 'download':
        return 'bg-green-100 text-green-800 dark:bg-green-900 dark:text-green-200';
      case 'login':
        return 'bg-purple-100 text-purple-800 dark:bg-purple-900 dark:text-purple-200';
      case 'script':
        return 'bg-orange-100 text-orange-800 dark:bg-orange-900 dark:text-orange-200';
      case 'source':
        return 'bg-cyan-100 text-cyan-800 dark:bg-cyan-900 dark:text-cyan-200';
      default:
        return 'bg-gray-100 text-gray-800 dark:bg-gray-900 dark:text-gray-200';
    }
  };

  const getPluginTypeLabel = (type: string) => {
    switch (type.toLowerCase()) {
      case 'metadata':
        return t('settings.metadata');
      case 'download':
        return t('settings.download');
      case 'login':
        return t('settings.login');
      case 'script':
        return t('settings.script');
      case 'source':
        return t('settings.source');
      default:
        return type;
    }
  };

  const actionButtons = (
    <div class="flex items-center gap-2">
      {/* Mobile: icon buttons */}
      <Button
        variant="default"
        size="icon"
        onClick={() => setInstallDialogOpen(true)}
        class="sm:hidden shrink-0"
        aria-label={t('settings.pluginInstall')}
        title={t('settings.pluginInstall')}
      >
        <Download class="w-4 h-4" />
      </Button>
      <Button
        variant="outline"
        size="icon"
        onClick={handleCheckAllUpdates}
        disabled={checkingAllUpdates()}
        class="sm:hidden shrink-0"
        aria-label={t('settings.pluginCheckUpdate')}
        title={t('settings.pluginCheckUpdate')}
      >
        <Search class={`w-4 h-4 ${checkingAllUpdates() ? 'animate-pulse' : ''}`} />
      </Button>

      {/* Desktop: text buttons */}
      <Button
        variant="default"
        onClick={() => setInstallDialogOpen(true)}
        class="hidden sm:inline-flex items-center space-x-2 shrink-0"
      >
        <Download class="w-4 h-4" />
        <span>{t('settings.pluginInstall')}</span>
      </Button>
      <Button
        variant="outline"
        onClick={handleCheckAllUpdates}
        disabled={checkingAllUpdates()}
        class="hidden sm:inline-flex items-center space-x-2 shrink-0"
      >
        <Search class={`w-4 h-4 ${checkingAllUpdates() ? 'animate-pulse' : ''}`} />
        <span>{t('settings.pluginCheckUpdate')}</span>
      </Button>
    </div>
  );

  return (
    <SettingsPageWrapper
      title={t('settings.plugins')}
      description={t('settings.pluginsDescription')}
      icon={<Package class="w-5 h-5" />}
      requireAdmin
      actions={actionButtons}
    >
      <Tabs value={activeType()} onValueChange={setActiveType}>
        <TabsList class="flex flex-wrap justify-start h-auto">
          <TabsTrigger value="all">{t('settings.all')}</TabsTrigger>
          <For each={availableTypes()}>
            {(type) => (
              <TabsTrigger value={type}>
                {getPluginTypeLabel(type)}
              </TabsTrigger>
            )}
          </For>
        </TabsList>
      </Tabs>

      <Show
        when={!loading()}
        fallback={
          <div class="text-center py-12">
            <Spinner size="lg" />
            <p class="text-muted-foreground mt-4">{t('common.loading')}</p>
          </div>
        }
      >
        <Show
          when={filteredPlugins().length > 0}
          fallback={
            <div class="text-center py-12">
              <Package class="w-12 h-12 text-muted-foreground mx-auto mb-4" />
              <p class="text-muted-foreground">{t('settings.noPlugins')}</p>
            </div>
          }
        >
          <div class="grid gap-4 md:grid-cols-2 lg:grid-cols-3">
            <For each={filteredPlugins()}>
              {(plugin) => (
                <PluginCard
                  plugin={plugin}
                  checkUpdateResult={checkResults()[plugin.namespace] ?? null}
                  checkingUpdate={!!checkingNamespaces()[plugin.namespace]}
                  onToggleStatus={handleTogglePluginStatus}
                  onOpenConfig={handleOpenConfig}
                  onDelete={handleDeletePlugin}
                  onUpdate={handleUpdatePlugin}
                  onCheckUpdate={handleCheckUpdatePlugin}
                  getPluginTypeColor={getPluginTypeColor}
                  getPluginTypeLabel={getPluginTypeLabel}
                />
              )}
            </For>
          </div>
        </Show>
      </Show>

      <PluginConfigDialog
        open={configDialogOpen()}
        onOpenChange={setConfigDialogOpen}
        plugin={selectedPlugin()}
        onConfigSaved={handleConfigSaved}
      />

      <PluginInstallDialog
        open={installDialogOpen()}
        onOpenChange={setInstallDialogOpen}
        onInstalled={handleInstallSuccess}
      />
    </SettingsPageWrapper>
  );
}
