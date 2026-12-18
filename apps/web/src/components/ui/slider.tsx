import { progressFillClassName, progressSurfaceClassName } from '@/components/ui/progress-theme';
import { omit } from 'solid-js';
import { cn } from '@/lib/utils/utils';

export function Slider(props: Record<string, any>) {
  const rest = omit(props, 'class', 'value', 'onValueChange', 'onChange', 'max', 'min', 'step', 'trackClassName', 'rangeClassName', 'bufferedPercent', 'ref');
  const value = () => props.value ?? [0];
  const max = () => props.max ?? 100;
  const min = () => props.min ?? 0;
  const step = () => props.step ?? 1;
  const clampedBuffered = () => {
    if (props.bufferedPercent == null) return null;
    return Math.max(0, Math.min(1, props.bufferedPercent));
  };
  return (
    <div class={cn('relative flex w-full touch-none select-none items-center', props.class)}>
      <div class={cn('relative h-2 w-full grow overflow-hidden rounded-full', progressSurfaceClassName, props.trackClassName)}>
        {clampedBuffered() != null && (
          <div
            class="absolute h-full bg-black/25 dark:bg-white/20 transition-[width] duration-300 ease-out"
            style={{ width: (clampedBuffered()! * 100) + '%' }}
          />
        )}
        <div
          class={cn('absolute h-full', progressFillClassName, props.rangeClassName)}
          style={{ width: (((value()[0] - min()) / (max() - min())) * 100) + '%' }}
        />
      </div>
      <input
        type="range"
        min={min()}
        max={max()}
        step={step()}
        value={value()[0]}
        onInput={(e) => {
          const next = [parseFloat((e.currentTarget as HTMLInputElement).value)];
          props.onValueChange?.(next);
          props.onChange?.(e);
        }}
        class="absolute inset-0 h-full w-full cursor-pointer opacity-0"
        ref={props.ref}
        {...rest}
      />
    </div>
  );
}
