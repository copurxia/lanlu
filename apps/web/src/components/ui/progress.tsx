import { progressFillClassName, progressSurfaceClassName } from '@/components/ui/progress-theme';
import { omit } from 'solid-js';
import { cn } from '@/lib/utils/utils';

export function Progress(props: Record<string, any>) {
  const rest = omit(props, 'class', 'value');
  return (
    <div
      class={cn('relative h-2 w-full overflow-hidden rounded-full', progressSurfaceClassName, props.class)}
      {...rest}
    >
      <div
        class={cn('h-full transition-all duration-300 ease-in-out', progressFillClassName)}
        style={{ width: (props.value || 0) + '%' }}
      />
    </div>
  );
}
