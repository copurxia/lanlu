import { Show } from 'solid-js';
import { Sparkles } from '@lucide/solid';
import { Button } from '@/components/ui/button';
import { useAssistant } from '@/contexts/AssistantContext';
import { useLanguage } from '@/contexts/LanguageContext';
import { cn } from '@/lib/utils/utils';

/**
 * 顶栏 AI 助手入口：仅在服务端启用且已配置时显示。
 */
export function AssistantLauncher() {
  const assistant = useAssistant();
  const { t } = useLanguage();
  return (
    <Show when={assistant.available}>
      <Button
        type="button"
        variant="ghost"
        size="sm"
        onClick={() => assistant.togglePanel()}
        aria-label={t('assistant.open')}
        title={t('assistant.open')}
        aria-pressed={assistant.open}
        class={cn(
          'flex items-center gap-2 px-3 py-2 rounded-md text-sm font-medium transition-colors',
          assistant.open
            ? 'bg-primary text-primary-foreground hover:bg-primary/90'
            : 'text-muted-foreground hover:text-foreground hover:bg-muted'
        )}
      >
        <Sparkles class="h-4 w-4" />
        <span class="hidden xl:inline">{t('assistant.title')}</span>
      </Button>
    </Show>
  );
}
