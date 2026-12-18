import { createMemo, createSignal, onSettled, Show } from 'solid-js';
import { Dynamic } from '@solidjs/web';
import { LayoutGrid, List, MessageCircle, MessageSquareText, Rows3 } from '@lucide/solid';
import { Button } from '@/components/ui/button';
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
  const nextMode = createMemo<HomeViewMode>(() => {
    return VIEW_OPTIONS[(currentIndex() + 1) % VIEW_OPTIONS.length].value;
  });
  const nextLabel = createMemo(() => {
    const nextIndex = (currentIndex() + 1) % VIEW_OPTIONS.length;
    return t(VIEW_OPTIONS[nextIndex].labelKey);
  });

  const currentIcon = () => VIEW_OPTIONS[currentIndex()].icon;

  return (
    <Button
      variant="ghost"
      size="icon"
      class="h-9 w-9 rounded-md text-muted-foreground hover:bg-muted hover:text-foreground"
      title={t('home.switchView') + ' · ' + currentLabel() + ' -> ' + nextLabel()}
      aria-label={t('home.switchView') + ' · ' + currentLabel() + ' -> ' + nextLabel()}
      onClick={() => applyModeChange(nextMode())}
    >
      <Dynamic component={currentIcon()} class="h-4 w-4" />
      <span class="sr-only">{t('home.switchView') + ' · ' + currentLabel() + ' -> ' + nextLabel()}</span>
    </Button>
  );
}
