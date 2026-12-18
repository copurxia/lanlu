import { MediaMasonryGrid } from '@/components/media/MediaMasonryGrid';
import type { Archive } from '@/types/archive';
import type { Tankoubon } from '@/types/tankoubon';

type HomeMediaMasonryProps = {
  items: Array<Archive | Tankoubon>;
  selectionMode: boolean;
  selectedArchiveIds: Set<string>;
  selectedTankoubonIds: Set<string>;
  onRequestEnterSelection: () => void;
  onToggleArchiveSelect: (id: string, selected: boolean) => void;
  onToggleTankoubonSelect: (id: string, selected: boolean) => void;
  scrollContainerRef?: { current: HTMLElement | null };
};

export function HomeMediaMasonry(props: HomeMediaMasonryProps) {
  return (
    <MediaMasonryGrid
      items={props.items}
      selectionMode={props.selectionMode}
      selectedArchiveIds={props.selectedArchiveIds}
      selectedTankoubonIds={props.selectedTankoubonIds}
      onRequestEnterSelection={props.onRequestEnterSelection}
      onToggleArchiveSelect={props.onToggleArchiveSelect}
      onToggleTankoubonSelect={props.onToggleTankoubonSelect}
      scrollContainerRef={props.scrollContainerRef}
    />
  );
}
