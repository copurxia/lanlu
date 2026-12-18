import { createMemo, createSignal, createTrackedEffect, onSettled, For, Show } from 'solid-js';
import { Dynamic } from '@solidjs/web';
import { useLocation } from '@solidjs/router';
import {
  BookOpen,
  Calendar,
  ChevronDown,
  Clock,
  Filter,
  Folder,
  FolderOpen,
  Globe,
  Search,
  Star,
  Tag,
} from '@lucide/solid';
import { Collapsible, CollapsibleContent, CollapsibleTrigger } from '@/components/ui/collapsible';
import { Skeleton } from '@/components/ui/skeleton';
import { SettingsNav } from '@/components/settings/SettingsNav';
import { useLanguage } from '@/contexts/LanguageContext';
import { CategoryService, type Category } from '@/lib/services/category-service';
import {
  getSmartFilterName,
  type SmartFilter,
  SmartFilterService,
} from '@/lib/services/smart-filter-service';
import {
  SourcePluginService,
  type SourcePluginSummary,
} from '@/lib/services/source-plugin-service';
import {
  buildCategoryHref,
  getSmartFilterSidebarState,
  isCategoryActive,
} from '@/lib/sidebar-navigation';
import { cn } from '@/lib/utils/utils';
import { logger } from '@/lib/utils/logger';

const ICON_MAP: Record<string, any> = {
  BookOpen,
  Tag,
  Calendar,
  Clock,
  Star,
  Filter,
  Search,
};

const itemClassName =
  'flex items-center gap-2 rounded-lg px-3 py-2 text-sm font-medium transition-colors';

function getSmartFilterIcon(iconName: string) {
  const Icon = ICON_MAP[iconName] || Filter;
  return <Dynamic component={Icon} class="h-4 w-4" />;
}

function SidebarSection(props: { title: string; children: any }) {
  return (
    <section class="space-y-2">
      <h2 class="px-3 text-xs font-medium uppercase tracking-wide text-muted-foreground">
        {props.title}
      </h2>
      <div class="space-y-1">{props.children}</div>
    </section>
  );
}

interface AppSidebarNavProps {
  mode: 'home' | 'settings';
  categories?: Category[];
  categoriesLoading?: boolean;
  activeCategoryId?: string;
  onNavigate?: () => void;
  class?: string;
  fetchCategories?: boolean;
}

function SidebarSkeleton(props: { lines?: number }) {
  return (
    <div class="space-y-1">
      <For each={Array.from({ length: props.lines ?? 4 })}>
        {() => (
          <div class="flex items-center gap-3 rounded-lg px-3 py-2">
            <Skeleton class="h-4 w-4 rounded-sm" />
            <Skeleton class="h-4 flex-1" />
            <Skeleton class="h-4 w-8" />
          </div>
        )}
      </For>
    </div>
  );
}

export function AppSidebarNav(props: AppSidebarNavProps) {
  const location = useLocation();
  const searchParams = () => new URLSearchParams(location.search);
  const languageCtx = useLanguage();
  const { t } = languageCtx;
  const [smartFilters, setSmartFilters] = createSignal<SmartFilter[]>([]);
  const [smartFiltersLoading, setSmartFiltersLoading] = createSignal(true);
  const [internalCategories, setInternalCategories] = createSignal<Category[]>([]);
  const [internalCategoriesLoading, setInternalCategoriesLoading] = createSignal(false);
  const [sourcePlugins, setSourcePlugins] = createSignal<SourcePluginSummary[]>([]);
  const [sourcePluginsLoading, setSourcePluginsLoading] = createSignal(true);
  const [sourcePluginsOpen, setSourcePluginsOpen] = createSignal(false);

  onSettled(() => {
    let cancelled = false;

    const loadSourcePlugins = async () => {
      try {
        setSourcePluginsLoading(true);
        const plugins = await SourcePluginService.listSourcePlugins();
        if (cancelled) return;
        setSourcePlugins(plugins.filter((p) => p.enabled));
      } catch (error) {
        if (!cancelled) logger.apiError('load source plugins', error);
      } finally {
        if (!cancelled) setSourcePluginsLoading(false);
      }
    };

    void loadSourcePlugins();

    return () => {
      cancelled = true;
    };
  });

  const enabledSourcePlugins = () => sourcePlugins().filter((p) => p.enabled);

  const categories = () => (props.fetchCategories ? internalCategories() : (props.categories ?? []));
  const categoriesLoading = () =>
    props.fetchCategories ? internalCategoriesLoading() : !!props.categoriesLoading;

  onSettled(() => {
    let cancelled = false;

    const loadSmartFilters = async () => {
      try {
        setSmartFiltersLoading(true);
        const filters = await SmartFilterService.getPublicFilters();
        if (cancelled) return;
        setSmartFilters(
          filters
            .filter((filter) => filter.enabled !== false)
            .sort((left, right) => (left.sort_order_num ?? 0) - (right.sort_order_num ?? 0))
        );
      } catch (error) {
        if (!cancelled) logger.apiError('load public smart filters', error);
      } finally {
        if (!cancelled) setSmartFiltersLoading(false);
      }
    };

    void loadSmartFilters();

    return () => {
      cancelled = true;
    };
  });

  createTrackedEffect(() => {
    if (!props.fetchCategories) return;

    let cancelled = false;

    const loadCategories = async () => {
      try {
        setInternalCategoriesLoading(true);
        const cats = await CategoryService.getAllCategories();
        if (cancelled) return;
        setInternalCategories(cats);
      } catch (error) {
        if (!cancelled) logger.apiError('load categories', error);
      } finally {
        if (!cancelled) setInternalCategoriesLoading(false);
      }
    };

    void loadCategories();

    return () => {
      cancelled = true;
    };
  });

  const enabledCategories = createMemo(() =>
    categories()
      .filter((category) => category.enabled)
      .sort((left, right) => {
        if (left.sort_order !== right.sort_order) return left.sort_order - right.sort_order;
        return left.name.localeCompare(right.name);
      })
  );

  const totalCategoryCount = createMemo(() =>
    enabledCategories().reduce((total, category) => total + (category.archive_count || 0), 0)
  );

  const searchQuery = () => searchParams().get('q') || '';

  return (
    <div class={cn('h-full overflow-y-auto bg-background', props.class)}>
      <div class="space-y-6 px-4 pb-4">
        <Show when={props.mode === 'home'}>
          <SidebarSection title={t('home.categories')}>
            <a
              href={buildCategoryHref('all', searchParams())}
              onClick={props.onNavigate}
              class={cn(
                itemClassName,
                isCategoryActive({
                  pathname: location.pathname,
                  searchQuery: searchQuery(),
                  activeCategoryId: props.activeCategoryId ?? 'all',
                  categoryId: 'all',
                  searchParams: searchParams(),
                })
                  ? 'bg-primary text-primary-foreground'
                  : 'text-muted-foreground hover:bg-muted hover:text-foreground'
              )}
            >
              <FolderOpen class="h-4 w-4" />
              <span class="min-w-0 flex-1 truncate">{t('settings.all')}</span>
              <span class="text-xs tabular-nums">{totalCategoryCount()}</span>
            </a>

            <Show when={!categoriesLoading()} fallback={<SidebarSkeleton lines={4} />}>
              <Show
                when={enabledCategories().length > 0}
                fallback={<div class="px-3 py-2 text-sm text-muted-foreground">{t('home.noCategories')}</div>}
              >
                <For each={enabledCategories()}>
                  {(category) => (
                    <a
                      href={buildCategoryHref(category.catid, searchParams())}
                      onClick={props.onNavigate}
                      class={cn(
                        itemClassName,
                        isCategoryActive({
                          pathname: location.pathname,
                          searchQuery: searchQuery(),
                          activeCategoryId: props.activeCategoryId ?? 'all',
                          categoryId: category.catid,
                          searchParams: searchParams(),
                        })
                          ? 'bg-primary text-primary-foreground'
                          : 'text-muted-foreground hover:bg-muted hover:text-foreground'
                      )}
                    >
                      <Folder class="h-4 w-4" />
                      <span class="min-w-0 flex-1 truncate">{category.name}</span>
                      <span class="text-xs tabular-nums">{category.archive_count || 0}</span>
                    </a>
                  )}
                </For>
              </Show>
            </Show>
          </SidebarSection>

          <SidebarSection title={t('navigation.source')}>
            <Collapsible open={sourcePluginsOpen()} onOpenChange={setSourcePluginsOpen}>
              <CollapsibleTrigger asChild>
                <button
                  type="button"
                  class={cn(
                    itemClassName,
                    'w-full',
                    location.pathname === '/source'
                      ? 'bg-primary text-primary-foreground'
                      : 'text-muted-foreground hover:bg-muted hover:text-foreground'
                  )}
                >
                  <Search class="h-4 w-4" />
                  <span class="min-w-0 flex-1 text-left truncate">{t('source.browse')}</span>
                  <ChevronDown
                    class={cn(
                      'h-4 w-4 shrink-0 transition-transform',
                      sourcePluginsOpen() && 'rotate-180'
                    )}
                  />
                </button>
              </CollapsibleTrigger>
              <CollapsibleContent class="pl-4 space-y-1">
                <a
                  href="/source"
                  onClick={props.onNavigate}
                  class={cn(
                    itemClassName,
                    location.pathname === '/source'
                      ? 'bg-primary text-primary-foreground'
                      : 'text-muted-foreground hover:bg-muted hover:text-foreground'
                  )}
                >
                  <Globe class="h-4 w-4" />
                  <span class="min-w-0 flex-1 truncate">{t('source.browse')}</span>
                </a>

                <Show
                  when={!sourcePluginsLoading()}
                  fallback={<SidebarSkeleton lines={3} />}
                >
                  <Show
                    when={enabledSourcePlugins().length > 0}
                    fallback={
                      <div class="px-3 py-2 text-sm text-muted-foreground">
                        {t('source.empty')}
                      </div>
                    }
                  >
                    <For each={enabledSourcePlugins()}>
                      {(plugin) => (
                        <a
                          href={'/source?plugin=' + encodeURIComponent(plugin.namespace)}
                          onClick={props.onNavigate}
                          class={cn(
                            itemClassName,
                            'text-muted-foreground hover:bg-muted hover:text-foreground'
                          )}
                        >
                          <Globe class="h-4 w-4" />
                          <span class="min-w-0 flex-1 truncate">{plugin.name}</span>
                        </a>
                      )}
                    </For>
                  </Show>
                </Show>
              </CollapsibleContent>
            </Collapsible>
          </SidebarSection>

          <SidebarSection
            title={
              smartFilters().length > 0
                ? t('search.smartCategory') + ' (' + smartFilters().length + ')'
                : t('search.smartCategory')
            }
          >
            <Show when={!smartFiltersLoading()} fallback={<SidebarSkeleton lines={3} />}>
              <Show
                when={smartFilters().length > 0}
                fallback={<div class="px-3 py-2 text-sm text-muted-foreground">{t('common.noData')}</div>}
              >
                <For each={smartFilters()}>
                  {(filter) => {
                    const state = () =>
                      getSmartFilterSidebarState(filter, searchParams(), location.pathname);
                    return (
                      <a
                        href={state().href}
                        onClick={props.onNavigate}
                        class={cn(
                          itemClassName,
                          state().isActive
                            ? 'bg-primary text-primary-foreground'
                            : 'text-muted-foreground hover:bg-muted hover:text-foreground'
                        )}
                      >
                        {getSmartFilterIcon(filter.icon)}
                        <span class="min-w-0 flex-1 truncate">
                          {getSmartFilterName(filter, languageCtx.language)}
                        </span>
                      </a>
                    );
                  }}
                </For>
              </Show>
            </Show>
          </SidebarSection>
        </Show>

        <Show when={props.mode === 'settings'}>
          <SidebarSection title={t('navigation.settings')}>
            <SettingsNav onNavigate={props.onNavigate} />
          </SidebarSection>
        </Show>
      </div>
    </div>
  );
}
