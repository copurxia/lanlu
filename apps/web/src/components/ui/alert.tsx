import { cva, type VariantProps } from 'class-variance-authority';
import { omit } from 'solid-js';
import { cn } from '@/lib/utils/utils';

const alertVariants = cva(
  'relative w-full rounded-lg border p-4 [&>svg~*]:pl-7 [&>svg+div]:translate-y-[-3px] [&>svg]:absolute [&>svg]:left-4 [&>svg]:top-4 [&>svg]:text-foreground',
  {
    variants: {
      variant: {
        default: 'bg-background text-foreground',
        destructive: 'border-destructive/50 text-destructive dark:border-destructive [&>svg]:text-destructive',
      },
    },
    defaultVariants: { variant: 'default' },
  }
);

export function Alert(props: Record<string, any>) {
  const rest = omit(props, 'class', 'variant');
  return <div role="alert" class={cn(alertVariants({ variant: props.variant }), props.class)} {...rest}>{rest.children}</div>;
}

export function AlertTitle(props: Record<string, any>) {
  const rest = omit(props, 'class');
  return <h5 class={cn('mb-1 font-medium leading-none tracking-tight', props.class)} {...rest}>{rest.children}</h5>;
}

export function AlertDescription(props: Record<string, any>) {
  const rest = omit(props, 'class');
  return <div class={cn('text-sm [&_p]:leading-relaxed', props.class)} {...rest}>{rest.children}</div>;
}
