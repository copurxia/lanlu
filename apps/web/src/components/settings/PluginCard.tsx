import { createSignal, Show, For } from 'solid-js';
import { Plugin, PluginCheckUpdateResult } from '@/lib/services/plugin-service';
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from '@/components/ui/card';
import { Badge } from '@/components/ui/badge';
import { Button } from '@/components/ui/button';
import { Switch } from '@/components/ui/switch';
import { HtmlRenderer } from '@/components/ui/html-renderer';
import { useLanguage } from '@/contexts/LanguageContext';
import { Settings as SettingsIcon, Package, User, Calendar, Shield, Trash2, RefreshCw, Search } from '@lucide/solid';

interface PluginCardProps {
  plugin: Plugin;
  checkUpdateResult?: PluginCheckUpdateResult | null;
  checkingUpdate?: boolean;
  onToggleStatus: (namespace: string, enabled: boolean) => void;
  onOpenConfig: (plugin: Plugin) => void;
  onDelete: (plugin: Plugin) => void;
  onUpdate: (plugin: Plugin) => void;
  onCheckUpdate: (plugin: Plugin) => void;
  getPluginTypeColor: (type: string) => string;
  getPluginTypeLabel: (type: string) => string;
}

export function PluginCard(props: PluginCardProps) {
  const { t } = useLanguage();
  const [iconFailed, setIconFailed] = createSignal(false);

  return (
    <Card class="h-full flex flex-col">
      <CardHeader class="pb-3">
        <div class="flex items-start justify-between">
          <div class="flex-1 min-w-0">
            <CardTitle class="text-lg font-semibold truncate flex items-center space-x-2">
              <Show
                when={props.plugin.icon && !iconFailed()}
                fallback={<Package class="w-5 h-5 text-primary shrink-0" />}
              >
                <div class="relative w-5 h-5 shrink-0">
                  <img
                    src={props.plugin.icon}
                    alt={props.plugin.name}
                    class="absolute inset-0 h-full w-full object-contain rounded"
                    onError={() => setIconFailed(true)}
                  />
                </div>
              </Show>
              <span class="truncate">{props.plugin.name}</span>
            </CardTitle>
            <CardDescription class="text-sm mt-1">
              {t('settings.pluginNamespace')}: {props.plugin.namespace}
            </CardDescription>
          </div>
          <div class="flex flex-col items-end space-y-2">
            <Badge class={props.getPluginTypeColor(props.plugin.plugin_type)}>
              {props.getPluginTypeLabel(props.plugin.plugin_type)}
            </Badge>
            <div class="flex items-center space-x-2">
              <span class="text-sm text-muted-foreground">
                {props.plugin.enabled ? t('settings.enabled') : t('settings.disabled')}
              </span>
              <Switch
                checked={props.plugin.enabled}
                onCheckedChange={(enabled: boolean) => props.onToggleStatus(props.plugin.namespace, enabled)}
                disabled={!props.plugin.installed}
              />
            </div>
          </div>
        </div>
      </CardHeader>

      <CardContent class="flex-1 flex flex-col">
        <div class="space-y-3 flex-1">
          <div class="flex items-center space-x-2 text-sm text-muted-foreground">
            <User class="w-4 h-4" />
            <span>{t('settings.pluginAuthor')}: {props.plugin.author}</span>
          </div>

          <div class="flex items-center space-x-2 text-sm text-muted-foreground">
            <Calendar class="w-4 h-4" />
            <span>{t('settings.pluginVersion')}: {props.plugin.version}</span>
          </div>

          <div class="text-sm">
            <p class="font-medium text-foreground mb-1">{t('settings.pluginDescription')}:</p>
            <HtmlRenderer
              html={props.plugin.description}
              class="text-muted-foreground line-clamp-2 [&_br]:block [&_i]:inline-block [&_.fa-exclamation-circle]:text-yellow-500"
            />
          </div>

          <Show when={props.plugin.tags}>
            <div class="text-sm">
              <p class="font-medium text-foreground mb-1">{t('archive.tags')}:</p>
              <div class="flex flex-wrap gap-1">
                <For each={(props.plugin.tags ?? '').split(',')}>
                  {(tag) => (
                    <Badge
                      variant="outline"
                      class="text-xs border-border/60 bg-muted/40 hover:bg-muted/60 text-foreground font-medium"
                    >
                      {tag.trim()}
                    </Badge>
                  )}
                </For>
              </div>
            </div>
          </Show>

          <Show when={props.plugin.permissions && props.plugin.permissions.length > 0}>
            <div class="text-sm">
              <p class="font-medium text-foreground mb-1 flex items-center space-x-1">
                <Shield class="w-3 h-3" />
                <span>权限:</span>
              </p>
              <div class="flex flex-wrap gap-1">
                <For each={props.plugin.permissions ?? []}>
                  {(permission) => (
                    <Badge
                      variant="secondary"
                      class="text-xs bg-blue-50 hover:bg-blue-100 text-blue-700 dark:bg-blue-950 dark:hover:bg-blue-900 dark:text-blue-300 border-blue-200 dark:border-blue-800"
                    >
                      {permission.trim()}
                    </Badge>
                  )}
                </For>
              </div>
            </div>
          </Show>
        </div>

        <Show when={props.checkUpdateResult?.success}>
          <div class="pt-3 border-t border-border mt-4 text-sm">
            <p class="text-muted-foreground">
              {props.checkUpdateResult?.has_update
                ? t('settings.pluginUpdateAvailable', {
                    old: props.checkUpdateResult?.old_version || props.plugin.version,
                    new: props.checkUpdateResult?.new_version || '',
                  })
                : t('settings.pluginUpToDate')}
            </p>
            <Show when={props.checkUpdateResult?.reason}>
              <p class="text-xs text-muted-foreground mt-1">
                {t('settings.pluginUpdateReason')}: {props.checkUpdateResult?.reason}
                {props.checkUpdateResult?.clear_parameters
                  ? ' (' + t('settings.pluginUpdateWillClearParameters') + ')'
                  : ''}
              </p>
            </Show>
          </div>
        </Show>

        <div class="flex items-center justify-between pt-4 border-t border-border mt-4">
          <div class="flex items-center space-x-2">
            <Show when={props.plugin.update_url?.trim()}>
              <Button
                variant="ghost"
                size="sm"
                onClick={() => props.onCheckUpdate(props.plugin)}
                disabled={!!props.checkingUpdate}
                class="text-blue-600 hover:text-blue-700 hover:bg-blue-50 dark:text-blue-400 dark:hover:bg-blue-950"
                title={t('settings.pluginCheckUpdate')}
              >
                <Search class={'w-4 h-4 ' + (props.checkingUpdate ? 'animate-pulse' : '')} />
              </Button>
              <Button
                variant="ghost"
                size="sm"
                onClick={() => props.onUpdate(props.plugin)}
                class="text-blue-600 hover:text-blue-700 hover:bg-blue-50 dark:text-blue-400 dark:hover:bg-blue-950"
                title={t('settings.pluginUpdate')}
              >
                <RefreshCw class="w-4 h-4" />
              </Button>
            </Show>
            <Button
              variant="ghost"
              size="sm"
              onClick={() => props.onDelete(props.plugin)}
              class="text-red-600 hover:text-red-700 hover:bg-red-50 dark:text-red-400 dark:hover:bg-red-950"
              title={t('settings.pluginDelete')}
            >
              <Trash2 class="w-4 h-4" />
            </Button>
          </div>

          <Button
            variant="outline"
            size="sm"
            onClick={() => props.onOpenConfig(props.plugin)}
            disabled={!props.plugin.installed}
            class="flex items-center space-x-2"
          >
            <SettingsIcon class="w-4 h-4" />
            <span>{t('settings.configure')}</span>
          </Button>
        </div>
      </CardContent>
    </Card>
  );
}
