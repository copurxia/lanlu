import { cn } from '@/lib/utils/utils';

interface SpinnerProps {
  class?: string;
  size?: 'sm' | 'md' | 'lg';
}

export function Spinner(props: SpinnerProps) {
  const sizeClasses = { sm: 'w-4 h-4', md: 'w-6 h-6', lg: 'w-8 h-8' };
  return (
    <div
      class={cn(
        'animate-spin rounded-full border-2 border-gray-300 border-t-white',
        sizeClasses[props.size ?? 'md'],
        props.class
      )}
    />
  );
}
