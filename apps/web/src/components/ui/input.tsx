import { cn } from '@/lib/utils/utils';
import { omit } from 'solid-js';

export type InputProps = Record<string, any>;

export function Input(props: InputProps) {
  const rest = omit(props, 'class', 'type', 'onChange', 'onInput');
  return (
    <input
      type={props.type}
      class={cn(
        'flex h-10 w-full rounded-md border border-input bg-background px-3 py-2 text-sm ring-offset-background transition-[border-color,box-shadow,background-color] duration-150 ease-out file:border-0 file:bg-transparent file:text-sm file:font-medium placeholder:text-muted-foreground focus-visible:outline-hidden focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 disabled:cursor-not-allowed disabled:opacity-50',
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
