import { Show, For } from 'solid-js';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Skeleton } from '@/components/ui/skeleton';
import { BookOpen, Heart } from '@lucide/solid';
import { useLanguage } from '@/contexts/LanguageContext';
import { Archive } from '@/types/archive';
import { getArchiveAssetId } from '@/lib/utils/archive-assets';

interface RecentActivitySectionProps {
  title: string;
  icon: any;
  archives: Archive[];
  loading?: boolean;
  emptyMessage: string;
}

function RecentActivitySection(props: RecentActivitySectionProps) {
  const { t } = useLanguage();
  return (
    <Show
      when={!props.loading}
      fallback={
        <Card>
          <CardHeader>
            <CardTitle class="flex items-center gap-2 text-base">
              {props.icon}
              <Skeleton class="h-5 w-20" />
            </CardTitle>
          </CardHeader>
          <CardContent>
            <div class="space-y-3">
              <For each={[1, 2, 3]}>
                {(i) => (
                  <div class="flex items-center gap-3">
                    <Skeleton class="w-12 h-16 rounded" />
                    <Skeleton class="h-4 flex-1" />
                  </div>
                )}
              </For>
            </div>
          </CardContent>
        </Card>
      }
    >
      <Card>
        <CardHeader class="pb-3">
          <CardTitle class="flex items-center gap-2 text-base">
            {props.icon}
            {props.title}
          </CardTitle>
        </CardHeader>
        <CardContent>
          <Show
            when={props.archives.length > 0}
            fallback={
              <div class="py-8 text-center text-muted-foreground text-sm">
                {props.emptyMessage}
              </div>
            }
          >
            <div class="space-y-3">
              <For each={props.archives}>
                {(archive) => {
                  const coverAssetId = getArchiveAssetId(archive, 'cover');
                  return (
                    <a
                      href={'/archive?id=' + archive.arcid}
                      class="flex items-center gap-3 p-2 rounded-lg hover:bg-accent transition-colors"
                    >
                      <div class="relative w-12 h-16 shrink-0 rounded overflow-hidden bg-muted">
                        {coverAssetId ? (
                          <img
                            src={'/api/assets/' + coverAssetId}
                            alt={archive.title}
                            class="absolute inset-0 h-full w-full object-cover"
                          />
                        ) : (
                          <div class="absolute inset-0 flex items-center justify-center text-[10px] text-muted-foreground">
                            {t('archive.noCover')}
                          </div>
                        )}
                      </div>
                      <div class="flex-1 min-w-0">
                        <p class="text-sm font-medium leading-tight wrap-break-word">{archive.title}</p>
                        <p class="text-xs text-muted-foreground">
                          {t('dashboard.pagesCount', { count: archive.pagecount })}
                          {archive.progress > 0 && ' · ' + t('dashboard.readPages', { progress: archive.progress })}
                        </p>
                      </div>
                    </a>
                  );
                }}
              </For>
            </div>
          </Show>
        </CardContent>
      </Card>
    </Show>
  );
}

interface RecentActivityProps {
  recentRead: Archive[];
  recentFavorites: Archive[];
  loading?: boolean;
}

export function RecentActivity(props: RecentActivityProps) {
  const { t } = useLanguage();

  return (
    <div class="w-full max-w-full overflow-hidden">
      <div class="grid gap-4 md:grid-cols-2">
        <RecentActivitySection
          title={t('dashboard.recentRead')}
          icon={<BookOpen class="w-5 h-5" />}
          archives={props.recentRead}
          loading={props.loading}
          emptyMessage={t('dashboard.noRecentRead')}
        />
        <RecentActivitySection
          title={t('dashboard.recentFavorites')}
          icon={<Heart class="w-5 h-5" />}
          archives={props.recentFavorites}
          loading={props.loading}
          emptyMessage={t('dashboard.noRecentFavorites')}
        />
      </div>
    </div>
  );
}
