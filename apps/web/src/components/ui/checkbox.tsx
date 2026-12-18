import { Check } from '@lucide/solid';
import { omit } from 'solid-js';
import { cn } from '@/lib/utils/utils';

export function Checkbox(props: Record<string, any>) {
  const rest = omit(props, 'class', 'checked', 'onCheckedChange', 'disabled');
  const isChecked = () => props.checked === true || props.checked === 'indeterminate';
  return (
    <button
      type="button"
      role="checkbox"
      aria-checked={props.checked === 'indeterminate' ? 'mixed' : props.checked ? 'true' : 'false'}
      data-state={props.checked === 'indeterminate' ? 'indeterminate' : props.checked ? 'checked' : 'unchecked'}
      disabled={props.disabled}
      class={cn(
        'peer h-4 w-4 shrink-0 rounded-sm border border-primary ring-offset-background transition-[background-color,border-color,color,box-shadow,transform] duration-150 ease-out active:scale-90 focus-visible:outline-hidden focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 disabled:cursor-not-allowed disabled:opacity-50 data-[state=checked]:bg-primary data-[state=checked]:text-primary-foreground',
        props.class
      )}
      onClick={(e) => {
        if (props.disabled) return;
        props.onCheckedChange?.(!isChecked());
        rest.onClick?.(e);
      }}
      {...rest}
    >
      {isChecked() && (
        <span class="flex items-center justify-center text-current motion-safe:animate-check-in motion-reduce:animate-none">
          <Check class="h-4 w-4" />
        </span>
      )}
    </button>
  );
}
