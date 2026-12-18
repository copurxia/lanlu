import type { JSX } from '@solidjs/web';
import { MobileBottomNav } from '@/components/layout/MobileBottomNav';
import { cn } from '@/lib/utils/utils';

interface PageSidebarLayoutProps {
  sidebar: JSX.Element;
  children: JSX.Element;
  sidebarClassName?: string;
  mainClassName?: string;
  contentClassName?: string;
}

export function PageSidebarLayout(props: PageSidebarLayoutProps) {
  return (
    <div class="bg-background h-[calc(100dvh-var(--app-header-height,4rem))] overflow-hidden">
      <div class="flex h-full min-h-0">
        <aside
          class={cn(
            'hidden lg:block shrink-0 border-r border-border w-72 min-h-0 pt-4',
            props.sidebarClassName
          )}
        >
          {props.sidebar}
        </aside>

        <main
          class={cn(
            'flex-1 min-w-0 min-h-0 overflow-y-auto pb-[calc(env(safe-area-inset-bottom)+3.75rem)] lg:pb-2',
            props.mainClassName
          )}
        >
          <div class={cn('px-4 pt-4 pb-2', props.contentClassName)}>{props.children}</div>
        </main>
      </div>

      <MobileBottomNav />
    </div>
  );
}
