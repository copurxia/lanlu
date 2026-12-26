import { createMemo, createSignal, For, onSettled } from 'solid-js';
import { Dynamic } from '@solidjs/web';
import { Check, ChevronDown, LayoutGrid, List, MessageCircle, MessageSquareText, Rows3 } from '@lucide/solid';
import { Button } from '@/components/ui/button';
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuLabel,
  DropdownMenuSeparator,
  DropdownMenuTrigger,
} from '@/components/ui/dropdown-menu';
import { useLanguage } from '@/contexts/LanguageContext';
import { appEvents, AppEvents } from '@/lib/utils/events';
import {
  type HomeViewMode,
  DEFAULT_HOME_VIEW_MODE,
  HOME_VIEW_MODE_STORAGE_KEY,
  normalizeHomeViewMode,
} from '@/lib/utils/constants';

type ViewOption = {
  value: HomeViewMode;
  labelKey: string;
  icon: any;
};

const VIEW_OPTIONS: ViewOption[] = [
  { value: 'category-rows', labelKey: 'home.categoryRowsView', icon: Rows3 },
  { value: 'masonry', labelKey: 'home.masonryView', icon: LayoutGrid },
  { value: 'list', labelKey: 'home.listView', icon: List },
  { value: 'tweet', labelKey: 'home.tweetView', icon: MessageSquareText },
  { value: 'channel', labelKey: 'home.channelView', icon: MessageCircle },
];

function getStoredHomeViewMode(): HomeViewMode {
  if (typeof window === 'undefined') {
    return DEFAULT_HOME_VIEW_MODE;
  }
  return normalizeHomeViewMode(window.localStorage.getItem(HOME_VIEW_MODE_STORAGE_KEY));
}

export function HomeViewMenu() {
  const { t } = useLanguage();
  const [viewMode, setViewMode] = createSignal<HomeViewMode>(DEFAULT_HOME_VIEW_MODE);

  onSettled(() => {
    setViewMode(getStoredHomeViewMode());

    const handleViewModeChange = (nextMode?: HomeViewMode) => {
      setViewMode(normalizeHomeViewMode(nextMode));
    };

    appEvents.on(AppEvents.HOME_VIEW_MODE_CHANGE, handleViewModeChange);
    return () => appEvents.off(AppEvents.HOME_VIEW_MODE_CHANGE, handleViewModeChange);
  });

  const applyModeChange = (nextMode: HomeViewMode) => {
    setViewMode(nextMode);
    if (typeof window !== 'undefined') {
      window.localStorage.setItem(HOME_VIEW_MODE_STORAGE_KEY, nextMode);
    }
    appEvents.emit(AppEvents.HOME_VIEW_MODE_CHANGE, nextMode);
  };

  const currentIndex = createMemo(() => {
    const index = VIEW_OPTIONS.findIndex((item) => item.value === viewMode());
    return index >= 0 ? index : 0;
  });

  const currentLabel = createMemo(() => t(VIEW_OPTIONS[currentIndex()].labelKey));
  const currentIcon = () => VIEW_OPTIONS[currentIndex()].icon;
  const triggerLabel = () => `${t('home.switchView')} · ${currentLabel()}`;

  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>
        <Button
          variant="ghost"
          size="sm"
          class="h-9 gap-1.5 rounded-md px-2 text-muted-foreground hover:bg-muted hover:text-foreground"
          title={triggerLabel()}
          aria-label={triggerLabel()}
          aria-haspopup="menu"
        >
          <Dynamic component={currentIcon()} class="h-4 w-4" />
          <span class="hidden md:inline text-xs font-medium text-foreground">{currentLabel()}</span>
          <ChevronDown class="h-3.5 w-3.5 opacity-70" aria-hidden="true" />
        </Button>
      </DropdownMenuTrigger>
      <DropdownMenuContent align="end" class="w-44">
        <DropdownMenuLabel>{t('home.viewMode')}</DropdownMenuLabel>
        <DropdownMenuSeparator />
        <For each={VIEW_OPTIONS}>
          {(option) => (
            <DropdownMenuItem
              role="menuitemradio"
              tabIndex={0}
              aria-checked={viewMode() === option.value ? 'true' : 'false'}
              class="gap-2"
              onClick={() => applyModeChange(option.value)}
              onKeyDown={(event: KeyboardEvent) => {
                if (event.key !== 'Enter' && event.key !== ' ') return;
                event.preventDefault();
                (event.currentTarget as HTMLElement).click();
              }}
            >
              <Dynamic component={option.icon} class="h-4 w-4 shrink-0" />
              <span class="flex-1">{t(option.labelKey)}</span>
              {viewMode() === option.value ? <Check class="h-4 w-4 shrink-0" /> : null}
            </DropdownMenuItem>
          )}
        </For>
      </DropdownMenuContent>
    </DropdownMenu>
  );
}
