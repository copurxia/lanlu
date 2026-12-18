import { cn } from '@/lib/utils/utils';
import { omit } from 'solid-js';

export type TextareaProps = Record<string, any>;

export function Textarea(props: TextareaProps) {
  const rest = omit(props, 'class', 'onChange', 'onInput');
  return (
    <textarea
      class={cn(
        'flex min-h-[80px] w-full rounded-md border border-input bg-background px-3 py-2 text-sm ring-offset-background transition-[border-color,box-shadow,background-color] duration-150 ease-out placeholder:text-muted-foreground focus-visible:outline-hidden focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 disabled:cursor-not-allowed disabled:opacity-50',
        props.class
      )}
      onInput={(e) => {
        props.onInput?.(e);
        if (!props.onInput) props.onChange?.(e);
      }}
      {...rest}
    />
  );
}
