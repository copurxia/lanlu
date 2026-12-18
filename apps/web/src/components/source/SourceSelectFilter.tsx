import { For } from 'solid-js';
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@/components/ui/select';
import {
  getSelectFilterItems,
  toSelectFilterValue,
  toSourceFilterValue,
} from '@/lib/source-filter-options';
import type { SourceFilter } from '@/lib/services/source-plugin-service';

interface SourceSelectFilterProps {
  filter: SourceFilter;
  value: unknown;
  onValueChange: (value: string) => void;
}

export function SourceSelectFilter(props: SourceSelectFilterProps) {
  const selectItems = () => getSelectFilterItems(props.filter);

  return (
    <Select
      value={toSelectFilterValue(props.value)}
      onValueChange={(selectValue: string) => props.onValueChange(toSourceFilterValue(selectValue))}
    >
      <SelectTrigger class="w-auto min-w-[120px]">
        <SelectValue placeholder={props.filter.label} />
      </SelectTrigger>
      <SelectContent>
        <For each={selectItems()}>
          {(option) => (
            <SelectItem value={option.value}>
              {option.label}
            </SelectItem>
          )}
        </For>
      </SelectContent>
    </Select>
  );
}
