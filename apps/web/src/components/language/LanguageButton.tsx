import { Button } from '@/components/ui/button';
import { Languages } from '@lucide/solid';
import { useLanguage } from '@/contexts/LanguageContext';

export function LanguageButton() {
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
      class="h-9 w-9 rounded-md text-muted-foreground hover:text-foreground hover:bg-muted"
      title={languageCtx.language === 'zh' ? '切换到英文' : 'Switch to Chinese'}
    >
      <Languages class="h-4 w-4" />
      <span class="sr-only">{languageCtx.language === 'zh' ? '切换到英文' : 'Switch to Chinese'}</span>
    </Button>
  );
}
