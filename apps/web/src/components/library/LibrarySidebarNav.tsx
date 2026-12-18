import { BookOpen, Heart, History } from '@lucide/solid';
import { useLanguage } from '@/contexts/LanguageContext';
import { Badge } from '@/components/ui/badge';
import { TabsList, TabsTrigger } from '@/components/ui/tabs';
import { cn } from '@/lib/utils/utils';

interface LibrarySidebarNavProps {
  favoriteCount: number;
  historyCountLabel: string;
}

const triggerClassName = cn(
  'h-auto w-full justify-start rounded-lg px-3 py-2 text-sm font-medium shadow-none',
  'text-muted-foreground hover:bg-muted hover:text-foreground',
  'data-[state=active]:bg-primary data-[state=active]:text-primary-foreground data-[state=active]:shadow-none'
);

export function LibrarySidebarNav(props: LibrarySidebarNavProps) {
  const { t } = useLanguage();

  return (
    <div class="h-full overflow-y-auto bg-background">
      <div class="space-y-6 px-4 pb-4">
        <section class="space-y-2">
          <h2 class="px-3 text-xs font-medium uppercase tracking-wide text-muted-foreground">
            {t('library.title')}
          </h2>
          <TabsList class="flex h-auto w-full flex-col items-stretch gap-1 bg-transparent p-0">
            <TabsTrigger value="favorites" class={triggerClassName}>
              <div class="flex w-full items-center justify-between gap-2">
                <div class="flex items-center gap-2">
                  <Heart class="h-4 w-4" />
                  <span>{t('library.tabs.favorites')}</span>
                </div>
                <Badge variant="secondary" class="shrink-0">
                  {props.favoriteCount}
                </Badge>
              </div>
            </TabsTrigger>

            <TabsTrigger value="history" class={triggerClassName}>
              <div class="flex w-full items-center justify-between gap-2">
                <div class="flex items-center gap-2">
                  <History class="h-4 w-4" />
                  <span>{t('library.tabs.history')}</span>
                </div>
                <Badge variant="secondary" class="shrink-0">
                  {props.historyCountLabel}
                </Badge>
              </div>
            </TabsTrigger>
          </TabsList>
        </section>

        <section class="space-y-2">
          <h2 class="px-3 text-xs font-medium uppercase tracking-wide text-muted-foreground">
            {t('navigation.library')}
          </h2>
          <div class="rounded-lg border border-border/70 bg-muted/20 px-3 py-3 text-sm text-muted-foreground">
            <div class="flex items-center gap-2 text-foreground">
              <BookOpen class="h-4 w-4" />
              <span>{t('library.title')}</span>
            </div>
            <p class="mt-2 leading-6">{t('favorites.noFavoritesHint')}</p>
          </div>
        </section>
      </div>
    </div>
  );
}
