import { Button } from '@/components/ui/button';
import { Languages } from '@lucide/solid';
import { useLanguage } from '@/contexts/LanguageContext';
import { cn } from '@/lib/utils/utils';

export function LanguageButton(props: { class?: string; tabIndex?: number } = {}) {
  const languageCtx = useLanguage();

  const toggleLanguage = () => {
    languageCtx.setLanguage(languageCtx.language === 'zh' ? 'en' : 'zh');
  };

  return (
    <Button
      variant="ghost"
      size="icon"
      onClick={(e: MouseEvent) => {
        e.preventDefault();
        e.stopPropagation();
        toggleLanguage();
      }}
      tabIndex={props.tabIndex}
      class={cn('h-9 w-9 rounded-md text-muted-foreground hover:text-foreground hover:bg-muted', props.class)}
      title={languageCtx.language === 'zh' ? '切换到英文' : 'Switch to Chinese'}
      aria-label={languageCtx.language === 'zh' ? '切换到英文' : 'Switch to Chinese'}
    >
      <Languages class="h-4 w-4" />
      <span class="sr-only">{languageCtx.language === 'zh' ? '切换到英文' : 'Switch to Chinese'}</span>
    </Button>
  );
}
