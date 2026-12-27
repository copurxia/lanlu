import { createSignal, createTrackedEffect, For, Show } from 'solid-js';
import { Card, CardContent } from '@/components/ui/card';
import { logger } from '@/lib/utils/logger';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Textarea } from '@/components/ui/textarea';
import { Label } from '@/components/ui/label';
import { Switch } from '@/components/ui/switch';
import { Tabs, TabsContent, TabsList, TabsTrigger } from '@/components/ui/tabs';
import { Settings, Save, RefreshCw } from '@lucide/solid';
import { useToast } from '@/hooks/use-toast';
import { useLanguage } from '@/contexts/LanguageContext';
import { useAuth } from '@/contexts/AuthContext';
import { useDebounceCallback } from '@/hooks/common-hooks';
import { SystemSetting } from '@/lib/services/system-settings-api';

interface SettingsByCategory {
  [category: string]: SystemSetting[];
}

// 提取通用本地化函数到独立文件
const getLocalizedDescription = (description: Record<string, string> | string, currentLang: string): string => {
  // 如果已经是对象，直接查找
  if (typeof description === 'object' && description !== null) {
    return description[currentLang] || description['zh'] || description['en'] || '';
  }

  // 如果是字符串，尝试解析
  if (typeof description === 'string') {
    try {
      const descObj = JSON.parse(description);
      return descObj[currentLang] || descObj['zh'] || descObj['en'] || description;
    } catch {
      return description;
    }
  }

  return '';
};

export default function SystemSettingsPage() {
  const langCtx = useLanguage();
  const t = langCtx.t;
  const auth = useAuth();
  const { error: showError, success: showSuccess } = useToast();

  const [loading, setLoading] = createSignal(true);
  const [saving, setSaving] = createSignal(false);
  const [settings, setSettings] = createSignal<SettingsByCategory>({});
  const [activeTab, setActiveTab] = createSignal('storage');

  const categories = () => [
    { id: 'storage', name: t('settings.system.storage'), icon: '📁' },
    { id: 'webui', name: t('settings.system.webui'), icon: '🌐' },
    { id: 'plugins', name: t('settings.system.plugins'), icon: '🧩' },
    { id: 'performance', name: t('settings.system.performance'), icon: '⚡' },
    { id: 'server', name: t('settings.system.server'), icon: '🖥️' },
    { id: 'ssl', name: t('settings.system.ssl'), icon: '🔒' },
    { id: 'ai', name: t('settings.system.ai'), icon: '🤖' },
  ];

  function groupSettingsByCategory(list: SystemSetting[]): SettingsByCategory {
    const grouped: SettingsByCategory = {};
    list.forEach(setting => {
      if (!grouped[setting.category]) {
        grouped[setting.category] = [];
      }
      grouped[setting.category].push(setting);
    });
    return grouped;
  }

  const loadSettings = async () => {
    try {
      setLoading(true);
      const response = await fetch('/api/admin/system/settings');
      const data = await response.json();

      if (data.success) {
        const grouped = groupSettingsByCategory(data.data);
        setSettings(grouped);
      } else {
        showError(data.message || t('settings.system.loadError'));
      }
    } catch (error) {
      logger.apiError('load system settings', error as Error);
      showError(t('settings.system.loadError'));
    } finally {
      setLoading(false);
    }
  };

  // 使用防抖避免频繁调用
  const debouncedLoadSettings = useDebounceCallback(loadSettings, 300);

  // 初始加载 - 只在 isAuthenticated 变化时执行一次
  createTrackedEffect(() => {
    const isAuthenticated = auth.isAuthenticated;
    if (typeof window !== 'undefined' && isAuthenticated) {
      debouncedLoadSettings();
    }
  });

  const handleValueChange = (category: string, key: string, value: string) => {
    setSettings(prev => ({
      ...prev,
      [category]: (prev[category] || []).map(setting =>
        setting.key === key ? { ...setting, value } : setting
      ),
    }));
  };

  const handleSave = async (category: string) => {
    try {
      setSaving(true);
      const categorySettings = settings()[category] || [];

      const updates = categorySettings.map(setting => ({
        key: setting.key,
        value: setting.value,
      }));

      const response = await fetch('/api/admin/system/settings/batch', {
        method: 'PUT',
        headers: {
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          settings: updates.reduce((acc, item) => {
            acc[item.key] = item.value;
            return acc;
          }, {} as Record<string, string>),
        }),
      });

      const data = await response.json();

      if (data.success) {
        showSuccess(t('settings.system.saveSuccess'));
      } else {
        showError(data.message || t('settings.system.saveError'));
      }
    } catch (error) {
      logger.apiError('save system settings', error);
      showError(t('settings.system.saveError'));
    } finally {
      setSaving(false);
    }
  };

  const renderSettingInput = (setting: SystemSetting) => {
    const { key, value, valueType, description } = setting;
    // 解析本地化描述
    const localizedDesc = () => getLocalizedDescription(description, langCtx.language);

    switch (valueType) {
      case 'boolean':
        return (
          <div class="flex items-center space-x-2">
            <Switch
              checked={value === 'true'}
              onCheckedChange={(checked: boolean) =>
                handleValueChange(setting.category, key, checked.toString())
              }
            />
            <span class="text-sm text-muted-foreground">{localizedDesc()}</span>
          </div>
        );

      case 'integer':
        return (
          <div class="space-y-2">
            <Label for={key}>{localizedDesc()}</Label>
            <Input
              id={key}
              type="number"
              value={value}
              onChange={(e: any) =>
                handleValueChange(setting.category, key, e.target.value)
              }
            />
          </div>
        );

      case 'long':
        return (
          <div class="space-y-2">
            <Label for={key}>{localizedDesc()}</Label>
            <Input
              id={key}
              type="number"
              value={value}
              onChange={(e: any) =>
                handleValueChange(setting.category, key, e.target.value)
              }
            />
            <p class="text-xs text-muted-foreground">
              {t('settings.system.longHint')}
            </p>
          </div>
        );

      case 'text':
        return (
          <div class="space-y-2">
            <Label for={key}>{localizedDesc()}</Label>
            <Textarea
              id={key}
              rows={4}
              value={value}
              onChange={(e: any) =>
                handleValueChange(setting.category, key, e.target.value)
              }
              placeholder={t('settings.system.sourceListPlaceholder')}
            />
          </div>
        );

      case 'path':
        return (
          <div class="space-y-2">
            <Label for={key}>{localizedDesc()}</Label>
            <Input
              id={key}
              type="text"
              value={value}
              onChange={(e: any) =>
                handleValueChange(setting.category, key, e.target.value)
              }
              placeholder={t('settings.system.pathPlaceholder')}
            />
          </div>
        );

      default:
        return (
          <div class="space-y-2">
            <Label for={key}>{localizedDesc()}</Label>
            <Input
              id={key}
              type="text"
              value={value}
              onChange={(e: any) =>
                handleValueChange(setting.category, key, e.target.value)
              }
            />
          </div>
        );
    }
  };

  return (
    <Show
      when={auth.isAuthenticated}
      fallback={
        <div class="flex items-center justify-center h-64">
          <p class="text-muted-foreground">{t('common.unauthorized')}</p>
        </div>
      }
    >
      <Show
        when={!loading()}
        fallback={
          <div class="space-y-6">
            <div class="flex items-center justify-between">
              <div class="space-y-1">
                <h2 class="text-xl font-semibold flex items-center gap-2">
                  <Settings class="w-5 h-5" />
                  {t('settings.system.title')}
                </h2>
                <p class="text-sm text-muted-foreground">{t('settings.system.description')}</p>
              </div>
            </div>
            <Card>
              <CardContent class="pt-6">
                <div class="flex items-center justify-center h-64">
                  <RefreshCw class="w-8 h-8 animate-spin text-muted-foreground" />
                </div>
              </CardContent>
            </Card>
          </div>
        }
      >
        <div class="space-y-6">
          {/* 页面标题 */}
          <div class="flex items-center justify-between">
            <div class="space-y-1">
              <h2 class="text-xl font-semibold flex items-center gap-2">
                <Settings class="w-5 h-5" />
                {t('settings.system.title')}
              </h2>
              <p class="text-sm text-muted-foreground">{t('settings.system.description')}</p>
            </div>
          </div>

          {/* 设置选项卡 */}
          <Tabs value={activeTab()} onValueChange={setActiveTab}>
            <TabsList
              class="grid w-full mb-4"
              style={{ 'grid-template-columns': `repeat(${categories().length}, minmax(0, 1fr))` }}
            >
              <For each={categories()}>
                {(category) => (
                  <TabsTrigger value={category.id}>
                    <span class="mr-2">{category.icon}</span>
                    {category.name}
                  </TabsTrigger>
                )}
              </For>
            </TabsList>

            <For each={categories()}>
              {(category) => (
                <TabsContent value={category.id} class="mt-6">
                  <Card>
                    <CardContent class="p-6 space-y-6">
                      {category.id === 'ssl' && (
                        <div class="rounded-lg border border-border/60 bg-muted/30 p-4 text-sm text-muted-foreground">
                          <p>{t('settings.system.sslNotice')}</p>
                          <p class="mt-2">{t('settings.system.sslRestartHint')}</p>
                        </div>
                      )}

                      {category.id === 'performance' && (
                        <div class="rounded-lg border border-border/60 bg-muted/30 p-4 text-sm text-muted-foreground">
                          <p>{t('settings.system.performanceNotice')}</p>
                          <p class="mt-2">{t('settings.system.performanceRestartHint')}</p>
                        </div>
                      )}

                      {category.id === 'plugins' && (
                        <div class="rounded-lg border border-border/60 bg-muted/30 p-4 text-sm text-muted-foreground">
                          <p>{t('settings.system.pluginsNotice')}</p>
                        </div>
                      )}

                      {category.id === 'ai' && (
                        <div class="rounded-lg border border-border/60 bg-muted/30 p-4 text-sm text-muted-foreground">
                          <p>{t('settings.system.aiNotice')}</p>
                        </div>
                      )}

                      <For each={settings()[category.id] ?? []}>
                        {(setting) => (
                          <div>
                            {renderSettingInput(setting)}
                          </div>
                        )}
                      </For>

                      {(settings()[category.id]?.length ?? 0) > 0 && (
                        <div class="flex justify-end">
                          <Button
                            onClick={() => handleSave(category.id)}
                            disabled={saving()}
                            class="flex items-center gap-2"
                          >
                            <Save class="w-4 h-4" />
                            {saving() ? t('common.saving') : t('common.save')}
                          </Button>
                        </div>
                      )}
                    </CardContent>
                  </Card>
                </TabsContent>
              )}
            </For>
          </Tabs>
        </div>
      </Show>
    </Show>
  );
}
