import { cn } from '@/lib/utils/utils';
import { omit } from 'solid-js';
import { Dialog, DialogContent, useDialogContext } from './dialog';

export function AlertDialog(props: { open?: boolean; onOpenChange?: (open: boolean) => void; children?: any }) {
  return <Dialog open={props.open} onOpenChange={props.onOpenChange}>{props.children}</Dialog>;
}

export function AlertDialogHeader(props: { class?: string; children?: any }) {
  return (
    <div class={cn('flex flex-col gap-1.5 text-center sm:text-left px-6 pt-6 pb-4', props.class)}>
      {props.children}
    </div>
  );
}

export function AlertDialogTitle(props: { class?: string; children?: any }) {
  return <h2 class={cn('text-lg font-semibold', props.class)}>{props.children}</h2>;
}

export function AlertDialogDescription(props: { class?: string; children?: any }) {
  return <p class={cn('text-sm text-muted-foreground', props.class)}>{props.children}</p>;
}

export function AlertDialogContent(props: {
  class?: string;
  children?: any;
  size?: 'sm' | 'md' | 'lg' | 'xl' | 'fluid';
}) {
  return (
    <DialogContent size={props.size ?? 'md'} class={props.class}>
      {props.children}
    </DialogContent>
  );
}

export function AlertDialogFooter(props: { class?: string; children?: any }) {
  return (
    <div
      class={cn(
        'mt-auto flex flex-col-reverse gap-2 sm:flex-row sm:justify-end px-6 pt-4 pb-6 border-t',
        props.class
      )}
    >
      {props.children}
    </div>
  );
}

export function AlertDialogAction(props: {
  class?: string;
  children?: any;
  onClick?: () => void;
  disabled?: boolean;
  variant?: 'default' | 'destructive';
}) {
  const rest = omit(props, 'class', 'children', 'onClick', 'disabled', 'variant');
  const variant = () => props.variant ?? 'default';
  return (
    <button
      type="button"
      onClick={props.onClick}
      disabled={props.disabled}
      class={cn(
        'inline-flex h-10 items-center justify-center rounded-md px-4 py-2 text-sm font-semibold ring-offset-background transition-[color,background-color,border-color,box-shadow,transform] duration-150 ease-out active:scale-[0.97]',
        'focus-visible:outline-hidden focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2',
        'disabled:pointer-events-none disabled:opacity-50',
        variant() === 'destructive'
          ? 'bg-destructive text-destructive-foreground hover:bg-destructive/90'
          : 'bg-primary text-primary-foreground hover:bg-primary/90',
        props.class
      )}
      {...rest}
    >
      {props.children}
    </button>
  );
}

export function AlertDialogCancel(props: {
  class?: string;
  children?: any;
  onClick?: () => void;
}) {
  const ctx = useDialogContext();
  const rest = omit(props, 'class', 'children', 'onClick');
  return (
    <button
      type="button"
      onClick={() => {
        props.onClick?.();
        ctx.onOpenChange?.(false);
      }}
      class={cn(
        'mt-2 sm:mt-0 inline-flex h-10 items-center justify-center rounded-md border border-input bg-background px-4 py-2 text-sm font-semibold ring-offset-background transition-[color,background-color,border-color,box-shadow,transform] duration-150 ease-out active:scale-[0.97] hover:bg-accent hover:text-accent-foreground focus-visible:outline-hidden focus-visible:ring-2 focus-visible:ring-ring focus-visible:ring-offset-2 disabled:pointer-events-none disabled:opacity-50',
        props.class
      )}
      {...rest}
    >
      {props.children}
    </button>
  );
}
