import { Button } from '@/components/ui/button';
import { ThemeButton } from '@/components/theme/theme-toggle';
import { LanguageButton } from '@/components/language/LanguageButton';
import { ArrowLeft, Menu } from '@lucide/solid';
import type { JSX } from '@solidjs/web';

export function ReaderTopBar(props: {
  showToolbar: boolean;
  archiveTitle: string;
  onBack: () => void;
  onToggleSidebar: () => void;
  onToggleReadingMode: () => void;
  readingModeIcon: JSX.Element;
  readingModeText: string;
  t: (key: string) => string;
}) {
  return (
    <div
      class={`
        bg-background/95 backdrop-blur-xs border-b
        transition-all duration-250 ease-out
        will-change-transform will-change-opacity
        ${props.showToolbar ? 'h-auto translate-y-0 opacity-100' : 'h-0! -translate-y-4 opacity-0 overflow-hidden'}
      `}
    >
      <div
        class={`
          transition-all duration-250 ease-out
          ${props.showToolbar ? 'p-2 sm:p-3 opacity-100' : 'p-0 opacity-0'}
        `}
      >
        <div
          class={`flex items-center justify-between transition-all duration-250 ease-out ${
            props.showToolbar ? 'opacity-100 scale-100' : 'opacity-0 scale-95'
          }`}
        >
          <div
            class={`flex items-center space-x-2 transition-all duration-250 ease-out delay-50 ${
              props.showToolbar ? 'opacity-100 translate-x-0' : 'opacity-0 -translate-x-4'
            }`}
          >
            <Button
              variant="outline"
              size="sm"
              class="border-border bg-background hover:bg-accent hover:text-accent-foreground pointer-events-auto relative z-50"
              tabIndex={props.showToolbar ? 0 : -1}
              onClick={props.onBack}
              aria-label={props.t('reader.back')}
            >
              <ArrowLeft class="w-4 h-4 mr-2" />
              <span class="hidden sm:inline">{props.t('reader.back')}</span>
            </Button>

            <ThemeButton
              tabIndex={props.showToolbar ? 0 : -1}
              class={props.showToolbar ? '' : 'pointer-events-none'}
            />
            <LanguageButton
              tabIndex={props.showToolbar ? 0 : -1}
              class={props.showToolbar ? '' : 'pointer-events-none'}
            />

            <Button
              variant="ghost"
              size="icon"
              tabIndex={props.showToolbar ? 0 : -1}
              onClick={props.onToggleSidebar}
              class={`
                transition-all duration-250 ease-out delay-50
                ${props.showToolbar ? 'opacity-100 translate-x-0' : 'opacity-0 translate-x-4 pointer-events-none'}
              `}
              title={props.t('reader.navigation')}
              aria-label={props.t('reader.navigation')}
            >
              <Menu class="w-5 h-5" />
            </Button>
          </div>

          {props.archiveTitle && (
            <div
              class={`flex items-center justify-center flex-1 min-w-0 px-2 sm:px-4 transition-all duration-250 ease-out delay-75 ${
                props.showToolbar ? 'opacity-100 scale-100' : 'opacity-0 scale-95'
              }`}
            >
              <h1
                class="text-xs sm:text-sm font-medium text-foreground truncate max-w-[42vw] sm:max-w-md text-center"
                title={props.archiveTitle}
              >
                {props.archiveTitle}
              </h1>
            </div>
          )}

          <Button
            variant="outline"
            size="sm"
            tabIndex={props.showToolbar ? 0 : -1}
            aria-label={props.readingModeText}
            title={props.readingModeText}
            onClick={props.onToggleReadingMode}
            class={`border-border bg-background hover:bg-accent hover:text-accent-foreground transition-all duration-250 ease-out delay-50 ${
              props.showToolbar ? 'opacity-100 translate-x-0' : 'opacity-0 translate-x-4'
            }`}
          >
            {props.readingModeIcon}
            <span class="ml-2 hidden sm:inline">{props.readingModeText}</span>
          </Button>
        </div>
      </div>
    </div>
  );
}
