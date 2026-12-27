import { Show } from 'solid-js';
import { Sparkles } from '@lucide/solid';
import { useAssistant } from '@/contexts/AssistantContext';
import { useLanguage } from '@/contexts/LanguageContext';

/**
 * 移动端右下角悬浮入口：避开底部导航栏与 iOS 安全区。
 */
export function AssistantFab() {
  const assistant = useAssistant();
  const { t } = useLanguage();
  return (
    <Show when={assistant.available && !assistant.open}>
      <button
        type="button"
        onClick={() => assistant.openPanel()}
        aria-label={t('assistant.open')}
        title={t('assistant.open')}
        class="fixed right-4 z-40 flex h-12 w-12 items-center justify-center rounded-full bg-primary text-primary-foreground shadow-lg shadow-black/20 transition-transform duration-150 active:scale-95 lg:hidden"
        style={{ bottom: 'calc(env(safe-area-inset-bottom) + 4.75rem)' }}
      >
        <Sparkles class="h-5 w-5" />
      </button>
    </Show>
  );
}
