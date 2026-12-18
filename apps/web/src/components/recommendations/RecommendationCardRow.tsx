import { createMemo, For } from 'solid-js';
import { ArchiveCard } from '@/components/archive/ArchiveCard';
import { TankoubonCard } from '@/components/tankoubon/TankoubonCard';
import { useScrollableCardCoverHeight } from '@/hooks/use-scrollable-card-cover-height';
import type { Archive } from '@/types/archive';
import type { RecommendationItem, RecommendationItemType, RecommendationScene } from '@/types/recommendation';
import type { Tankoubon } from '@/types/tankoubon';

function isTankoubonItem(item: RecommendationItem): item is Tankoubon {
  return 'tankoubon_id' in item;
}

type RecommendationCardRowProps = {
  items: RecommendationItem[];
  scene: RecommendationScene;
  seedEntityType?: RecommendationItemType;
  seedEntityId?: string;
  cardSurfaceClassName?: string;
  onOpenReader?: (itemType: RecommendationItemType, itemId: string) => void;
  onOpenDetails?: (itemType: RecommendationItemType, itemId: string) => void;
  onFavorite?: (itemType: RecommendationItemType, itemId: string) => void;
};

function ArchiveRecommendationCard(props: {
  archive: Archive;
  index: number;
  scene: RecommendationScene;
  seedEntityType?: RecommendationItemType;
  seedEntityId?: string;
  cardSurfaceClassName?: string;
  onOpenReader?: (itemType: RecommendationItemType, itemId: string) => void;
  onOpenDetails?: (itemType: RecommendationItemType, itemId: string) => void;
  onFavorite?: (itemType: RecommendationItemType, itemId: string) => void;
  coverHeight?: number;
  reportAspectRatio: (key: string, aspectRatio: number) => void;
}) {
  return (
    <div class="w-32 sm:w-36 md:w-40 lg:w-44 xl:w-48 shrink-0">
      <ArchiveCard
        archive={props.archive}
        index={props.index}
        priority={props.index < 2}
        disableContentVisibility
        coverHeight={props.coverHeight}
        surfaceClassName={props.cardSurfaceClassName}
        onCoverAspectRatioChange={(aspectRatio) => props.reportAspectRatio(`archive:${props.archive.arcid}`, aspectRatio)}
        recommendationContext={{
          scene: props.scene,
          seedEntityType: props.seedEntityType,
          seedEntityId: props.seedEntityId,
        }}
        onRecommendationOpenReader={props.onOpenReader}
        onRecommendationOpenDetails={props.onOpenDetails}
        onRecommendationFavorite={props.onFavorite}
      />
    </div>
  );
}

function TankoubonRecommendationCard(props: {
  tankoubon: Tankoubon;
  index: number;
  scene: RecommendationScene;
  seedEntityType?: RecommendationItemType;
  seedEntityId?: string;
  cardSurfaceClassName?: string;
  onOpenReader?: (itemType: RecommendationItemType, itemId: string) => void;
  onOpenDetails?: (itemType: RecommendationItemType, itemId: string) => void;
  onFavorite?: (itemType: RecommendationItemType, itemId: string) => void;
  coverHeight?: number;
  reportAspectRatio: (key: string, aspectRatio: number) => void;
}) {
  return (
    <div class="w-32 sm:w-36 md:w-40 lg:w-44 xl:w-48 shrink-0">
      <TankoubonCard
        tankoubon={props.tankoubon}
        priority={props.index < 2}
        disableContentVisibility
        coverHeight={props.coverHeight}
        surfaceClassName={props.cardSurfaceClassName}
        onCoverAspectRatioChange={(aspectRatio) => props.reportAspectRatio(`tankoubon:${props.tankoubon.tankoubon_id}`, aspectRatio)}
        recommendationContext={{
          scene: props.scene,
          seedEntityType: props.seedEntityType,
          seedEntityId: props.seedEntityId,
        }}
        onRecommendationOpenReader={props.onOpenReader}
        onRecommendationOpenDetails={props.onOpenDetails}
        onRecommendationFavorite={props.onFavorite}
      />
    </div>
  );
}

export function RecommendationCardRow(props: RecommendationCardRowProps) {
  const itemKeys = createMemo(() => props.items.map((item) => (
    isTankoubonItem(item) ? `tankoubon:${item.tankoubon_id}` : `archive:${item.arcid}`
  )));
  const coverState = useScrollableCardCoverHeight(itemKeys);

  return (
    <div class="flex items-start gap-4 overflow-x-auto pb-2 pr-2">
      <For each={props.items}>
        {(item, index) =>
          isTankoubonItem(item) ? (
            <TankoubonRecommendationCard
              index={index()}
              tankoubon={item}
              coverHeight={coverState.sharedCoverHeight}
              reportAspectRatio={coverState.reportAspectRatio}
              scene={props.scene}
              seedEntityType={props.seedEntityType}
              seedEntityId={props.seedEntityId}
              cardSurfaceClassName={props.cardSurfaceClassName}
              onOpenReader={props.onOpenReader}
              onOpenDetails={props.onOpenDetails}
              onFavorite={props.onFavorite}
            />
          ) : (
            <ArchiveRecommendationCard
              archive={item}
              index={index()}
              coverHeight={coverState.sharedCoverHeight}
              reportAspectRatio={coverState.reportAspectRatio}
              scene={props.scene}
              seedEntityType={props.seedEntityType}
              seedEntityId={props.seedEntityId}
              cardSurfaceClassName={props.cardSurfaceClassName}
              onOpenReader={props.onOpenReader}
              onOpenDetails={props.onOpenDetails}
              onFavorite={props.onFavorite}
            />
          )
        }
      </For>
    </div>
  );
}
