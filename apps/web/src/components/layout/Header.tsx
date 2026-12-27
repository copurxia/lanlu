import { createEffect, createSignal, createTrackedEffect, onSettled, Show, For } from 'solid-js';
import { Dynamic } from '@solidjs/web';
import { Button } from '@/components/ui/button';
import { SearchBar, type SearchBarHandle } from '@/components/search/SearchBar';
import { RecommendationService } from '@/lib/services/recommendation-service';
import { ThemeToggle, ThemeButton } from '@/components/theme/theme-toggle';
import { LanguageButton } from '@/components/language/LanguageButton';
import { AssistantLauncher } from '@/components/assistant/AssistantLauncher';
import { HomeViewMenu } from '@/components/layout/HomeViewMenu';
import { UserMenu } from '@/components/user/UserMenu';
import { AppSidebarNav } from '@/components/layout/AppSidebarNav';
import { Sheet, SheetContent, SheetTitle } from '@/components/ui/sheet';
import { Menu, Home, Shuffle, Settings, ArrowLeft, LogIn, Filter, Search, Globe } from '@lucide/solid';
import { useNavigate, useLocation } from '@solidjs/router';
import { useAppBack } from '@/hooks/use-app-back';
import { useLanguage } from '@/contexts/LanguageContext';
import { useAuth } from '@/contexts/AuthContext';
import { useServerInfo } from '@/contexts/ServerInfoContext';
import { Logo } from '@/components/brand/Logo';
import { appEvents, AppEvents } from '@/lib/utils/events';
import { buildReaderPath } from '@/lib/utils/reader';
import {
  SourcePluginService,
  type SourcePluginSummary,
} from '@/lib/services/source-plugin-service';
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from '@/components/ui/dropdown-menu';

export function Header() {
  const { t } = useLanguage();
  const auth = useAuth();
  const serverInfo = useServerInfo();
  let headerRef: HTMLElement | undefined;
  const [mobileMenuOpen, setMobileMenuOpen] = createSignal(false);
  const [mobileSearchOpen, setMobileSearchOpen] = createSignal(false);
  let mobileSearchRef: SearchBarHandle | null = null;
  const [randomLoading, setRandomLoading] = createSignal(false);
  const location = useLocation();
  const navigate = useNavigate();
  const appBack = useAppBack();
  const isSettingsPage = () => location.pathname.startsWith('/settings');
  const isLibraryPage = () => location.pathname.startsWith('/library');
  const showBackButton = () => location.pathname !== '/' && !isSettingsPage() && !isLibraryPage();

  const [sourcePlugins, setSourcePlugins] = createSignal<SourcePluginSummary[]>([]);
  const [sourcePluginsLoading, setSourcePluginsLoading] = createSignal(true);
  const [scrolled, setScrolled] = createSignal(false);

  onSettled(() => {
    let cancelled = false;
    SourcePluginService.listSourcePlugins()
      .then((data) => {
        if (cancelled) return;
        setSourcePlugins(data.filter((p) => p.enabled));
      })
      .catch(() => {
        if (!cancelled) setSourcePlugins([]);
      })
      .finally(() => {
        if (!cancelled) setSourcePluginsLoading(false);
      });
    return () => {
      cancelled = true;
    };
  });

  const enabledSourcePlugins = () => sourcePlugins().filter((p) => p.enabled);

  onSettled(() => {
    if (typeof window === 'undefined') return;
    const updateScrolled = () => {
      const mainScrollTop = document.querySelector('main')?.scrollTop ?? 0;
      setScrolled(window.scrollY > 4 || mainScrollTop > 4);
    };
    updateScrolled();
    window.addEventListener('scroll', updateScrolled, { passive: true, capture: true });
    return () => window.removeEventListener('scroll', updateScrolled, true);
  });

  onSettled(() => {
    if (typeof window === 'undefined') return;
    const el = headerRef;
    if (!el) return;

    const root = document.documentElement;
    const update = () => {
      root.style.setProperty('--app-header-height', el.offsetHeight + 'px');
    };
    update();

    const ro = new ResizeObserver(() => update());
    ro.observe(el);
    window.addEventListener('resize', update);

    return () => {
      ro.disconnect();
      window.removeEventListener('resize', update);
    };
  });

  createEffect(
    () => location.pathname,
    () => {
      setMobileSearchOpen(false);
    }
  );

  const handleBack = () => {
    appBack('/');
  };

  const handleRandomRead = async () => {
    try {
      setRandomLoading(true);
      const recommendations = await RecommendationService.getDiscover({ count: 8 });
      const archiveTarget = recommendations.find((item) => 'arcid' in item);
      if (archiveTarget && 'arcid' in archiveTarget) {
        await RecommendationService.recordInteraction({
          scene: 'discover',
          item_type: 'archive',
          item_id: archiveTarget.arcid,
          interaction_type: 'open_reader',
        });
        navigate(buildReaderPath(archiveTarget.arcid, archiveTarget.progress));
        return;
      }
      const tankTarget = recommendations.find((item) => 'tankoubon_id' in item && item.children?.[0]);
      if (tankTarget && 'tankoubon_id' in tankTarget) {
        const firstArchiveId = tankTarget.children?.[0];
        if (firstArchiveId) {
          await RecommendationService.recordInteraction({
            scene: 'discover',
            item_type: 'tankoubon',
            item_id: tankTarget.tankoubon_id,
            interaction_type: 'open_reader',
          });
          navigate(buildReaderPath(firstArchiveId));
        }
      }
    } catch (error) {
      console.error('Failed to get random archive:', error);
    } finally {
      setRandomLoading(false);
    }
  };

  const navigation = () => [
    { name: t('navigation.home'), href: '/', icon: Home, action: undefined as (() => void) | undefined },
    { name: t('navigation.random'), href: '#', icon: Shuffle, action: () => { void handleRandomRead(); } },
  ];

  const isSourceActive = () => location.pathname === '/source';

  return (
    <header
      ref={(el) => { headerRef = el; }}
      class={
        'sticky top-0 z-50 border-b border-border/70 transition-colors ' +
        (scrolled()
          ? 'bg-background/70 backdrop-blur-md dark:bg-background/70'
          : 'bg-background')
      }
    >
      <div class="mx-auto px-4 py-2 sm:py-3">
        <div class="relative flex items-center justify-between">
          <div
            class={
              'flex items-center gap-3 transition-opacity duration-200 ' +
              (mobileSearchOpen()
                ? 'opacity-0 pointer-events-none md:opacity-100 md:pointer-events-auto'
                : 'opacity-100')
            }
          >
            <Show when={isSettingsPage() || location.pathname === '/'}>
              <Button
                variant="ghost"
                size="sm"
                class="md:hidden"
                onClick={() => setMobileMenuOpen(true)}
              >
                <Menu class="h-5 w-5" />
              </Button>
            </Show>

            <Show when={showBackButton()}>
              <Button
                variant="ghost"
                size="sm"
                onClick={handleBack}
                class="px-2"
                aria-label={t('common.back')}
                title={t('common.back')}
              >
                <ArrowLeft class="h-4 w-4" />
              </Button>
            </Show>

            <button
              type="button"
              onClick={() => {
                appEvents.emit(AppEvents.SEARCH_RESET);
                navigate('/');
              }}
              class="flex items-center gap-2 hover:opacity-80 transition-opacity"
              aria-label={t('navigation.home')}
              title={t('navigation.home')}
            >
              <Logo width={32} height={32} />
              <span class="font-semibold text-lg hidden sm:inline-block">
                {serverInfo.serverName}
              </span>
            </button>
          </div>

          <div
            class={
              'md:hidden absolute inset-0 flex items-center gap-2 min-w-0 bg-background transition-all duration-200 ease-out ' +
              (mobileSearchOpen()
                ? 'opacity-100 translate-y-0 pointer-events-auto'
                : 'opacity-0 -translate-y-2 pointer-events-none')
            }
            onBlur={(e) => {
              if (!mobileSearchOpen()) return;
              const next = e.relatedTarget as Node | null;
              if (next && e.currentTarget.contains(next)) return;
              setMobileSearchOpen(false);
            }}
          >
            <div class="flex-1 min-w-0">
              <SearchBar
                ref={(h: SearchBarHandle | null) => { mobileSearchRef = h; }}
                autoFocus={mobileSearchOpen()}
                compact={false}
                onSubmitted={() => setMobileSearchOpen(false)}
              />
            </div>
            <Show when={location.pathname === '/'}>
              <Button
                type="button"
                variant="ghost"
                size="icon"
                class="h-10 w-10 shrink-0"
                onClick={() => appEvents.emit(AppEvents.FILTER_OPEN)}
                aria-label={t('common.filter')}
                title={t('common.filter')}
              >
                <Filter class="h-5 w-5" />
              </Button>
            </Show>
          </div>

          <div class="hidden md:flex flex-1 max-w-xl mx-8 items-center gap-2">
            <div class="min-w-0 flex-1">
              <SearchBar />
            </div>
            <Show when={location.pathname === '/'}>
              <Button
                type="button"
                variant="ghost"
                size="icon"
                class="h-10 w-10 shrink-0"
                onClick={() => appEvents.emit(AppEvents.FILTER_OPEN)}
                aria-label={t('common.filter')}
                title={t('common.filter')}
              >
                <Filter class="h-5 w-5" />
              </Button>
            </Show>
          </div>

          <nav class="hidden md:flex items-center space-x-2">
            <div class="hidden lg:flex items-center space-x-2">
              <For each={navigation()}>
                {(item) => {
                  if (item.action) {
                    return (
                      <Button
                        variant="ghost"
                        size="sm"
                        onClick={() => item.action?.()}
                        disabled={randomLoading()}
                        class={
                          'flex items-center space-x-2 px-3 py-2 rounded-md text-sm font-medium transition-colors ' +
                          (randomLoading()
                            ? 'text-muted-foreground'
                            : 'text-muted-foreground hover:text-foreground hover:bg-muted')
                        }
                      >
                        <Dynamic component={item.icon} class={'h-4 w-4 ' + (randomLoading() ? 'animate-spin' : '')} />
                        <span>{item.name}</span>
                      </Button>
                    );
                  }
                  return (
                    <a
                      href={item.href}
                      class={
                        'flex items-center space-x-2 px-3 py-2 rounded-md text-sm font-medium transition-[color,background-color,transform] duration-150 ease-out active:scale-[0.97] ' +
                        (location.pathname === item.href
                          ? 'bg-primary text-primary-foreground'
                          : 'text-muted-foreground hover:text-foreground hover:bg-muted')
                      }
                    >
                      <Dynamic component={item.icon} class="h-4 w-4" />
                      <span>{item.name}</span>
                    </a>
                  );
                }}
              </For>

              <DropdownMenu>
                <DropdownMenuTrigger asChild>
                  <Button
                    variant="ghost"
                    size="sm"
                    class={
                      'flex items-center space-x-2 px-3 py-2 rounded-md text-sm font-medium transition-colors ' +
                      (isSourceActive()
                        ? 'bg-primary text-primary-foreground'
                        : 'text-muted-foreground hover:text-foreground hover:bg-muted')
                    }
                  >
                    <Globe class="h-4 w-4" />
                    <span>{t('navigation.source')}</span>
                  </Button>
                </DropdownMenuTrigger>
                <DropdownMenuContent align="start" class="min-w-[180px]">
                  <DropdownMenuItem asChild>
                    <a
                      href="/source"
                      class="flex items-center gap-2 cursor-pointer"
                    >
                      <Search class="h-4 w-4" />
                      <span>{t('source.browse')}</span>
                    </a>
                  </DropdownMenuItem>
                  <Show when={enabledSourcePlugins().length > 0 || sourcePluginsLoading()}>
                    <DropdownMenuSeparator />
                  </Show>
                  <Show
                    when={!sourcePluginsLoading()}
                    fallback={
                      <DropdownMenuItem disabled>
                        <span class="text-muted-foreground">{t('common.loading')}</span>
                      </DropdownMenuItem>
                    }
                  >
                    <Show
                      when={enabledSourcePlugins().length > 0}
                      fallback={
                        <DropdownMenuItem disabled>
                          <span class="text-muted-foreground">{t('source.empty')}</span>
                        </DropdownMenuItem>
                      }
                    >
                      <For each={enabledSourcePlugins()}>
                        {(plugin) => (
                          <DropdownMenuItem asChild>
                            <a
                              href={'/source?plugin=' + encodeURIComponent(plugin.namespace)}
                              class="flex items-center gap-2 cursor-pointer"
                            >
                              <Globe class="h-4 w-4" />
                              <span class="truncate">{plugin.name}</span>
                            </a>
                          </DropdownMenuItem>
                        )}
                      </For>
                    </Show>
                  </Show>
                </DropdownMenuContent>
              </DropdownMenu>
            </div>
            <AssistantLauncher />
            <UserMenu />
            <Show when={location.pathname === '/'}>
              <HomeViewMenu />
            </Show>
            <LanguageButton />
            <ThemeToggle />
          </nav>

          <div
            class={
              'md:hidden flex items-center space-x-1 transition-opacity duration-200 ' +
              (mobileSearchOpen() ? 'opacity-0 pointer-events-none' : 'opacity-100')
            }
          >
            <Button
              type="button"
              variant="ghost"
              size="sm"
              onClick={() => {
                mobileSearchRef?.focus();
                setMobileSearchOpen(true);
              }}
              aria-label={t('common.search')}
              title={t('common.search')}
            >
              <Search class="h-5 w-5" />
            </Button>
            <UserMenu />
            <ThemeButton />
            <Show when={location.pathname === '/'}>
              <HomeViewMenu />
            </Show>
            <LanguageButton />
          </div>
        </div>
      </div>

      <Show when={isSettingsPage() || location.pathname === '/'}>
        <Sheet open={mobileMenuOpen()} onOpenChange={setMobileMenuOpen}>
          <SheetContent side="left" class="w-[280px] p-0 flex flex-col">
            <div class="px-4 pt-4">
              <SheetTitle class="flex items-center gap-2">
                {isSettingsPage() ? (
                  <>
                    <Settings class="w-5 h-5" />
                    {t('settings.title')}
                  </>
                ) : (
                  <>
                    <Home class="w-5 h-5" />
                    {t('navigation.home')}
                  </>
                )}
              </SheetTitle>
            </div>
            <AppSidebarNav
              mode={isSettingsPage() ? 'settings' : 'home'}
              fetchCategories={!isSettingsPage()}
              onNavigate={() => setMobileMenuOpen(false)}
              class="flex-1"
            />

            <Show when={!auth.token}>
              <div class="px-4 pb-4">
                <Button
                  variant="ghost"
                  onClick={() => {
                    navigate('/login');
                    setMobileMenuOpen(false);
                  }}
                  class="flex items-center gap-2 px-3 py-2 rounded-md text-sm font-medium transition-colors justify-start text-muted-foreground hover:text-foreground hover:bg-muted w-full"
                >
                  <LogIn class="h-4 w-4" />
                  <span>{t('auth.login')}</span>
                </Button>
              </div>
            </Show>

            <div class="flex items-center gap-2 pt-3 border-t border-border px-4 pb-4">
              <ThemeButton />
              <Show when={location.pathname === '/'}>
                <HomeViewMenu />
              </Show>
              <LanguageButton />
            </div>
          </SheetContent>
        </Sheet>
      </Show>
    </header>
  );
}
