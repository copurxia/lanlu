import { createSignal } from 'solid-js';
import { useNavigate, useLocation } from '@solidjs/router';
import { BookOpen, Home, Settings, Shuffle } from '@lucide/solid';
import { RecommendationService } from '@/lib/services/recommendation-service';
import { useLanguage } from '@/contexts/LanguageContext';
import { cn } from '@/lib/utils/utils';
import { buildReaderPath } from '@/lib/utils/reader';

export function MobileBottomNav() {
  const { t } = useLanguage();
  const location = useLocation();
  const navigate = useNavigate();
  const [randomLoading, setRandomLoading] = createSignal(false);

  const isActiveHome = () => location.pathname === '/';
  const isActiveLibrary = () => location.pathname === '/library';
  const isActiveSettings = () => {
    const p = location.pathname ?? '';
    return p === '/settings' || p.startsWith('/settings/');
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

  return (
    <nav
      class="lg:hidden fixed bottom-0 left-0 right-0 z-50 border-t border-border bg-background/95 backdrop-blur-sm supports-backdrop-filter:bg-background/80"
      style={{
        'padding-top': '0.125rem',
        'padding-bottom': 'calc(env(safe-area-inset-bottom) + 0.25rem)',
      }}
      aria-label={t('common.menu')}
    >
      <div class="mx-auto grid h-14 max-w-md grid-cols-4">
        <a
          href="/"
          class={cn(
            'flex flex-col items-center justify-center gap-0.5 text-xs transition-[color,transform] duration-200 ease-out active:scale-95',
            isActiveHome() ? 'text-primary' : 'text-muted-foreground hover:text-foreground'
          )}
          aria-current={isActiveHome() ? 'page' : undefined}
        >
          <Home class="h-4 w-4" />
          <span>{t('navigation.home')}</span>
        </a>

        <a
          href="/library?tab=favorites"
          class={cn(
            'flex flex-col items-center justify-center gap-0.5 text-xs transition-[color,transform] duration-200 ease-out active:scale-95',
            isActiveLibrary() ? 'text-primary' : 'text-muted-foreground hover:text-foreground'
          )}
          aria-current={isActiveLibrary() ? 'page' : undefined}
        >
          <BookOpen class="h-4 w-4" />
          <span>{t('navigation.library')}</span>
        </a>

        <button
          type="button"
          onClick={() => { void handleRandomRead(); }}
          disabled={randomLoading()}
          class={cn(
            'flex flex-col items-center justify-center gap-0.5 text-xs transition-[color,transform] duration-200 ease-out active:scale-95',
            randomLoading() ? 'text-muted-foreground' : 'text-muted-foreground hover:text-foreground'
          )}
          aria-label={t('navigation.random')}
        >
          <Shuffle class={cn('h-4 w-4', randomLoading() && 'animate-spin')} />
          <span>{t('navigation.random')}</span>
        </button>

        <a
          href="/settings"
          class={cn(
            'flex flex-col items-center justify-center gap-0.5 text-xs transition-[color,transform] duration-200 ease-out active:scale-95',
            isActiveSettings() ? 'text-primary' : 'text-muted-foreground hover:text-foreground'
          )}
          aria-current={isActiveSettings() ? 'page' : undefined}
        >
          <Settings class="h-4 w-4" />
          <span>{t('navigation.settings')}</span>
        </a>
      </div>
    </nav>
  );
}
