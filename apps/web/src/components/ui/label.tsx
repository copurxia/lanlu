import { cn } from '@/lib/utils/utils';
import { omit } from 'solid-js';

export function Label(props: Record<string, any>) {
  const rest = omit(props, 'class');
  return (
    <label
      class={cn('text-sm font-medium leading-none peer-disabled:cursor-not-allowed peer-disabled:opacity-70', props.class)}
      {...rest}
    >
      {rest.children}
    </label>
  );
}
