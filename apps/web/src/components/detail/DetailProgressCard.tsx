import { Progress } from '@/components/ui/progress';
import { DetailSectionCard } from './DetailSectionCard';

type DetailProgressCardProps = {
  title: string;
  subtitle?: string;
  progress: number;
  total: number;
  percent: number;
};

export function DetailProgressCard(props: DetailProgressCardProps) {
  return (
    <DetailSectionCard title={props.title} subtitle={props.subtitle} variant="glass">
      <div class="flex items-end gap-3 mb-3">
        <strong class="text-4xl font-semibold tracking-tight leading-none">
          {props.percent}%
        </strong>
        <span class="pb-1 text-sm text-muted-foreground">
          {props.progress} / {props.total}
        </span>
      </div>
      <Progress class="h-2" value={props.percent} />
    </DetailSectionCard>
  );
}
