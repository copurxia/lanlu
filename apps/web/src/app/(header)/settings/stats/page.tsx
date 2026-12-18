import { createSignal, createTrackedEffect, For, Show } from 'solid-js';
import { clientOnly } from '@solidjs/web';
import { useNavigate } from '@solidjs/router';
import { BarChart3 } from '@lucide/solid';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Badge } from '@/components/ui/badge';
import { Skeleton } from '@/components/ui/skeleton';
import { useAuth } from '@/contexts/AuthContext';
import { useLanguage } from '@/contexts/LanguageContext';
import { useServerInfo } from '@/contexts/ServerInfoContext';
import { TagService } from '@/lib/services/tag-service';
import { logger } from '@/lib/utils/logger';
import { buildExactTagSearchQuery } from '@/lib/utils/tag-utils';
import { SettingsPageWrapper } from '@/components/settings/SettingsPageWrapper';
import { loadChunkWithRecovery } from '@/lib/utils/chunk-load-recovery';

type CloudItem = { tag: string; display: string; count: number };

const WordCloud = clientOnly(
  () => loadChunkWithRecovery(() => import('@/components/charts/WordCloud')),
  {
    export: 'WordCloud',
    lazy: true,
  }
);

export default function ServerInfoSettingsPage() {
  const langCtx = useLanguage();
  const t = langCtx.t;
  const navigate = useNavigate();
  const auth = useAuth();
  const serverCtx = useServerInfo();

  const isAdmin = () => auth.isAuthenticated && auth.user?.isAdmin === true;

  const [cloudLoading, setCloudLoading] = createSignal(false);
  const [cloudItems, setCloudItems] = createSignal<CloudItem[]>([]);

  createTrackedEffect(() => {
    const admin = isAdmin();
    const language = langCtx.language;
    if (!admin) return;
    let cancelled = false;

    (async () => {
      setCloudLoading(true);
      try {
        const res = await TagService.getCloud({ lang: language, limit: 200 });
        if (!cancelled) setCloudItems(res.items || []);
      } catch (e) {
        logger.apiError('fetch tag cloud', e);
        if (!cancelled) setCloudItems([]);
      } finally {
        if (!cancelled) setCloudLoading(false);
      }
    })();

    return () => {
      cancelled = true;
    };
  });

  const actions = (
    <Button variant="outline" onClick={serverCtx.refresh}>
      {t('common.refresh')}
    </Button>
  );

  return (
    <SettingsPageWrapper
      title={t('settings.stats')}
      description={t('settings.statsDescription')}
      icon={<BarChart3 class="w-5 h-5" />}
      requireAuth
      requireAdmin
      actions={actions}
    >
      <Card>
        <CardHeader class="pb-2">
          <CardTitle class="text-base">{t('settings.statsSystem')}</CardTitle>
        </CardHeader>
        <CardContent class="pt-0">
          <div class="grid grid-cols-1 sm:grid-cols-2 gap-x-6 gap-y-2 text-sm">
            <div class="flex items-center justify-between gap-3">
              <span class="text-muted-foreground">{t('settings.serverName')}</span>
              <span class="truncate">{serverCtx.serverInfo?.name ?? '-'}</span>
            </div>
            <div class="flex items-center justify-between gap-3">
              <span class="text-muted-foreground">{t('settings.serverVersion')}</span>
              <span class="truncate">{serverCtx.serverInfo?.version_desc ?? serverCtx.serverInfo?.version ?? '-'}</span>
            </div>
            <div class="flex items-center justify-between gap-3">
              <span class="text-muted-foreground">{t('settings.serverArchives')}</span>
              <span>{serverCtx.serverInfo?.total_archives ?? '-'}</span>
            </div>
            <div class="flex items-center justify-between gap-3">
              <span class="text-muted-foreground">{t('settings.serverPagesRead')}</span>
              <span>{serverCtx.serverInfo?.total_pages_read ?? '-'}</span>
            </div>
            <div class="flex items-center justify-between gap-3 sm:col-span-2">
              <span class="text-muted-foreground">{t('settings.dbExtensions')}</span>
              <Show when={(serverCtx.serverInfo?.db_extensions?.length ?? 0) > 0} fallback={<span>-</span>}>
                <span class="flex flex-wrap justify-end gap-1.5">
                  <For each={serverCtx.serverInfo?.db_extensions ?? []}>
                    {(ext) => (
                      <Badge
                        variant={ext.enabled ? 'default' : 'outline'}
                        title={ext.enabled && ext.version ? `${ext.name} ${ext.version}` : ext.name}
                      >
                        {ext.name}
                      </Badge>
                    )}
                  </For>
                </span>
              </Show>
            </div>
          </div>
          <Show when={serverCtx.serverInfo?.motd}>
            <div class="mt-3 text-sm text-muted-foreground whitespace-pre-wrap">{serverCtx.serverInfo?.motd}</div>
          </Show>
        </CardContent>
      </Card>

      <Card>
        <CardHeader class="pb-2">
          <CardTitle class="text-base">{t('settings.tagCloud')}</CardTitle>
        </CardHeader>
        <CardContent class="pt-0">
          {cloudLoading() ? (
            <div class="py-8 text-center text-muted-foreground">{t('common.loading')}</div>
          ) : cloudItems().length === 0 ? (
            <div class="py-8 text-center text-muted-foreground">{t('settings.tagCloudEmpty')}</div>
          ) : (
            <WordCloud
              fallback={<Skeleton class="h-[320px] w-full rounded-xl" />}
              items={cloudItems().map((i) => ({ id: i.tag, text: i.display, weight: i.count, meta: i.tag }))}
              onWordClick={(meta: any) => {
                const exactQuery = buildExactTagSearchQuery(String(meta || ''));
                if (!exactQuery) return;
                navigate(`/?q=${encodeURIComponent(exactQuery)}`);
              }}
              ariaLabel={t('settings.tagCloud')}
            />
          )}
        </CardContent>
      </Card>
    </SettingsPageWrapper>
  );
}
