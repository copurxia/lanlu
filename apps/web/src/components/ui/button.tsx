import { cva, type VariantProps } from 'class-variance-authority';
import { omit } from 'solid-js';
import { cn } from '@/lib/utils/utils';

const buttonVariants = cva(
  'inline-flex items-center justify-center gap-2 whitespace-nowrap rounded-md text-sm font-medium ring-offset-background transition-[color,background-color,border-color,box-shadow,transform,opacity] duration-150 ease-out active:scale-[0.97] focus-visible:outline-hidden focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 disabled:pointer-events-none disabled:opacity-50 [&_svg]:pointer-events-none [&_svg]:size-4 [&_svg]:shrink-0',
  {
    variants: {
      variant: {
        default: 'bg-primary text-primary-foreground hover:bg-primary/90',
        destructive: 'bg-destructive text-destructive-foreground hover:bg-destructive/90',
        outline: 'border border-input bg-background hover:bg-accent hover:text-accent-foreground',
        secondary: 'bg-secondary text-secondary-foreground hover:bg-secondary/80',
        ghost: 'hover:bg-accent hover:text-accent-foreground',
        link: 'text-primary underline-offset-4 hover:underline',
      },
      size: {
        default: 'h-10 px-4 py-2',
        sm: 'h-9 rounded-md px-3',
        lg: 'h-11 rounded-md px-8',
        icon: 'h-10 w-10',
      },
    },
    defaultVariants: {
      variant: 'default',
      size: 'default',
    },
  }
);

export interface ButtonProps extends Record<string, any>, VariantProps<typeof buttonVariants> {
  asChild?: boolean;
}

export function Button(props: ButtonProps) {
  const rest = omit(props, 'class', 'variant', 'size', 'asChild');
  const cls = () => cn(buttonVariants({ variant: props.variant, size: props.size }), props.class);
  if (props.asChild) {
    return (
      <span class={cls()} {...rest}>
        {rest.children}
      </span>
    );
  }
  return (
    <button class={cls()} {...rest}>
      {rest.children}
    </button>
  );
}

export { buttonVariants };
