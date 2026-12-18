import { cn } from '@/lib/utils/utils';
import { omit } from 'solid-js';

export function Skeleton(props: Record<string, any>) {
  const rest = omit(props, 'class');
  return <div class={cn('animate-pulse rounded-md bg-muted', props.class)} {...rest} />;
}
