import { cn } from '@/lib/utils/utils';
import { omit } from 'solid-js';

function box(base: string) {
  return function CardPart(props: Record<string, any>) {
    const rest = omit(props, 'class');
    return <div class={cn(base, props.class)} {...rest}>{rest.children}</div>;
  };
}

const Card = box('rounded-lg border bg-card text-card-foreground shadow-xs');
const CardHeader = box('flex flex-col space-y-1.5 p-6');
const CardContent = box('p-6 pt-0');
const CardFooter = box('flex items-center p-6 pt-0');

function CardTitle(props: Record<string, any>) {
  const rest = omit(props, 'class');
  return <h3 class={cn('text-2xl font-semibold leading-none tracking-tight', props.class)} {...rest}>{rest.children}</h3>;
}

function CardDescription(props: Record<string, any>) {
  const rest = omit(props, 'class');
  return <p class={cn('text-sm text-muted-foreground', props.class)} {...rest}>{rest.children}</p>;
}

export { Card, CardHeader, CardFooter, CardTitle, CardDescription, CardContent };
