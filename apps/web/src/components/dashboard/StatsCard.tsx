import { Show } from 'solid-js';
import { Card, CardContent } from '@/components/ui/card';
import { Skeleton } from '@/components/ui/skeleton';

interface StatsCardProps {
  title: string;
  value: number | string;
  icon: any;
  description?: string;
  loading?: boolean;
}

export function StatsCard(props: StatsCardProps) {
  return (
    <Show
      when={!props.loading}
      fallback={
        <Card>
          <CardContent class="p-6">
            <div class="flex items-center justify-between">
              <Skeleton class="h-4 w-4" />
              <Skeleton class="h-8 w-16" />
            </div>
            <Skeleton class="h-4 w-24 mt-2" />
          </CardContent>
        </Card>
      }
    >
      <Card>
        <CardContent class="p-6">
          <div class="flex items-center justify-between">
            <div class="text-muted-foreground">{props.icon}</div>
            <div class="text-2xl font-bold">
              {typeof props.value === 'number' ? props.value.toLocaleString() : props.value}
            </div>
          </div>
          <div class="mt-2">
            <p class="text-sm font-medium text-muted-foreground">{props.title}</p>
            <Show when={props.description}>
              <p class="text-xs text-muted-foreground mt-1">{props.description}</p>
            </Show>
          </div>
        </CardContent>
      </Card>
    </Show>
  );
}
