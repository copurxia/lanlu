import { For, createMemo } from 'solid-js';
import { ArchiveCard } from '@/components/archive/ArchiveCard';
import { TankoubonCard } from '@/components/tankoubon/TankoubonCard';
import { useScrollableCardCoverHeight } from '@/hooks/use-scrollable-card-cover-height';
import { Archive } from '@/types/archive';
import type { RecommendationItemType } from '@/types/recommendation';
import { Tankoubon } from '@/types/tankoubon';

export function isTankoubonItem(item: Archive | Tankoubon): item is Tankoubon {
  return 'tankoubon_id' in item;
}

function HomeScrollableTankoubonCard(props: {
  itemKey: string;
  index: number;
  coverHeight?: number;
  selectionMode: boolean;
  selected: boolean;
  enterSelectionMode: () => void;
  toggleTankoubonSelect: (id: string, selected: boolean) => void;
  tankoubon: Tankoubon;
  reportAspectRatio: (key: string, aspectRatio: number) => void;
  onRecommendationOpenReader?: (itemType: RecommendationItemType, itemId: string) => void;
  onRecommendationFavorite?: (itemType: RecommendationItemType, itemId: string) => void;
}) {
  return (
    <div class="w-32 sm:w-36 md:w-40 lg:w-44 xl:w-48 shrink-0">
      <TankoubonCard
        tankoubon={props.tankoubon}
        priority={props.index < 2}
        disableContentVisibility
        coverHeight={props.coverHeight}
        selectable
        selectionMode={props.selectionMode}
        selected={props.selected}
        onRequestEnterSelection={props.enterSelectionMode}
        onToggleSelect={(nextSelected) => props.toggleTankoubonSelect(props.tankoubon.tankoubon_id, nextSelected)}
        onCoverAspectRatioChange={(aspectRatio) => props.reportAspectRatio(props.itemKey, aspectRatio)}
        recommendationContext={{ scene: 'discover' }}
        onRecommendationOpenReader={props.onRecommendationOpenReader}
        onRecommendationFavorite={props.onRecommendationFavorite}
      />
    </div>
  );
}

function HomeScrollableArchiveCard(props: {
  archive: Archive;
  itemKey: string;
  index: number;
  coverHeight?: number;
  selectionMode: boolean;
  selected: boolean;
  enterSelectionMode: () => void;
  toggleArchiveSelect: (id: string, selected: boolean) => void;
  reportAspectRatio: (key: string, aspectRatio: number) => void;
  onRecommendationOpenReader?: (itemType: RecommendationItemType, itemId: string) => void;
  onRecommendationFavorite?: (itemType: RecommendationItemType, itemId: string) => void;
}) {
  return (
    <div class="w-32 sm:w-36 md:w-40 lg:w-44 xl:w-48 shrink-0">
      <ArchiveCard
        archive={props.archive}
        index={props.index}
        priority={props.index < 2}
        disableContentVisibility
        coverHeight={props.coverHeight}
        selectable
        selectionMode={props.selectionMode}
        selected={props.selected}
        onRequestEnterSelection={props.enterSelectionMode}
        onToggleSelect={(nextSelected) => props.toggleArchiveSelect(props.archive.arcid, nextSelected)}
        onCoverAspectRatioChange={(aspectRatio) => props.reportAspectRatio(props.itemKey, aspectRatio)}
        recommendationContext={{ scene: 'discover' }}
        onRecommendationOpenReader={props.onRecommendationOpenReader}
        onRecommendationFavorite={props.onRecommendationFavorite}
      />
    </div>
  );
}

export function HomeScrollableCardRow(props: {
  items: (Archive | Tankoubon)[];
  selectionMode: boolean;
  selectedArchiveIds: Set<string>;
  selectedTankoubonIds: Set<string>;
  enterSelectionMode?: () => void;
  toggleArchiveSelect?: (id: string, selected: boolean) => void;
  toggleTankoubonSelect?: (id: string, selected: boolean) => void;
  onRequestEnterSelection?: () => void;
  onToggleArchiveSelect?: (id: string, selected: boolean) => void;
  onToggleTankoubonSelect?: (id: string, selected: boolean) => void;
  onRecommendationOpenReader?: (itemType: RecommendationItemType, itemId: string) => void;
  onRecommendationFavorite?: (itemType: RecommendationItemType, itemId: string) => void;
}) {
  const enterSelectionMode = () => props.enterSelectionMode ?? props.onRequestEnterSelection ?? (() => {});
  const toggleArchiveSelect = () => props.toggleArchiveSelect ?? props.onToggleArchiveSelect ?? (() => {});
  const toggleTankoubonSelect = () => props.toggleTankoubonSelect ?? props.onToggleTankoubonSelect ?? (() => {});
  const itemKeys = createMemo(() => props.items.map((item) => (
    isTankoubonItem(item) ? `tankoubon:${item.tankoubon_id}` : `archive:${item.arcid}`
  )));
  const coverHeightState = useScrollableCardCoverHeight(itemKeys);

  return (
    <div class="flex items-start gap-4 overflow-x-auto pb-2 pr-2">
      <For each={props.items}>
        {(item, index) => {
          const itemKey = isTankoubonItem(item) ? `tankoubon:${item.tankoubon_id}` : `archive:${item.arcid}`;
          return (
            isTankoubonItem(item) ? (
              <HomeScrollableTankoubonCard
                itemKey={itemKey}
                index={index()}
                coverHeight={coverHeightState.sharedCoverHeight}
                selectionMode={props.selectionMode}
                selected={props.selectedTankoubonIds.has(item.tankoubon_id)}
                enterSelectionMode={enterSelectionMode()}
                toggleTankoubonSelect={toggleTankoubonSelect()}
                tankoubon={item}
                reportAspectRatio={coverHeightState.reportAspectRatio}
                onRecommendationOpenReader={props.onRecommendationOpenReader}
                onRecommendationFavorite={props.onRecommendationFavorite}
              />
            ) : (
              <HomeScrollableArchiveCard
                archive={item}
                itemKey={itemKey}
                index={index()}
                coverHeight={coverHeightState.sharedCoverHeight}
                selectionMode={props.selectionMode}
                selected={props.selectedArchiveIds.has(item.arcid)}
                enterSelectionMode={enterSelectionMode()}
                toggleArchiveSelect={toggleArchiveSelect()}
                reportAspectRatio={coverHeightState.reportAspectRatio}
                onRecommendationOpenReader={props.onRecommendationOpenReader}
                onRecommendationFavorite={props.onRecommendationFavorite}
              />
            )
          );
        }}
      </For>
    </div>
  );
}
