import { Archive } from '@/types/archive';
import { BaseMediaCard } from '@/components/ui/base-media-card';
import { FavoriteService } from '@/lib/services/favorite-service';
import { getArchiveAssetId } from '@/lib/utils/archive-assets';
import type { RecommendationItemType, RecommendationScene } from '@/types/recommendation';
import type { MenuItem } from '@/components/ui/unified-menu';

interface ArchiveCardProps {
  archive: Archive;
  index?: number;
  priority?: boolean;  // 优先加载图片（用于首屏 LCP 优化）
  disableContentVisibility?: boolean;
  coverHeight?: number;
  surfaceClassName?: string;
  selectable?: boolean;
  selectionMode?: boolean;
  selected?: boolean;
  onToggleSelect?: (selected: boolean) => void;
  onRequestEnterSelection?: () => void;
  onFavoriteChange?: () => void;
  extraMenuItems?: MenuItem[];
  detailPath?: string;
  readerPath?: string;
  onCoverAspectRatioChange?: (aspectRatio: number) => void;
  recommendationContext?: {
    scene: RecommendationScene;
    seedEntityType?: RecommendationItemType;
    seedEntityId?: string;
  };
  onRecommendationOpenReader?: (itemType: RecommendationItemType, itemId: string) => void;
  onRecommendationOpenDetails?: (itemType: RecommendationItemType, itemId: string) => void;
  onRecommendationFavorite?: (itemType: RecommendationItemType, itemId: string) => void;
}

export function ArchiveCard(props: ArchiveCardProps) {
  const coverAssetId = () => getArchiveAssetId(props.archive, 'cover');
  const coverUrl = () => props.archive.cover_url?.trim() || undefined;

  const handleFavoriteToggle = async (id: string, isFavorite: boolean) => {
    const success = await FavoriteService.setFavorite('archive', id, !isFavorite);
    if (success) props.onFavoriteChange?.();
    return success;
  };

  return (
    <BaseMediaCard
      id={props.archive.arcid}
      title={props.archive.title}
      thumbnailId={props.archive.arcid}
      thumbnailAssetId={coverAssetId()}
      thumbnailUrl={!coverAssetId() ? coverUrl() : undefined}
      tags={props.archive.tags}
      summary={props.archive.description}
      pagecount={props.archive.pagecount}
      progress={props.archive.progress}
      isnew={props.archive.isnew}
      isfavorite={props.archive.isfavorite}
      type="archive"
      index={props.index ?? 0}
      priority={props.priority ?? false}
      disableContentVisibility={props.disableContentVisibility ?? false}
      coverHeight={props.coverHeight}
      surfaceClassName={props.surfaceClassName}
      detailPath={props.detailPath}
      readerPath={props.readerPath}
      onFavoriteToggle={handleFavoriteToggle}
      selectable={props.selectable ?? false}
      selectionMode={props.selectionMode ?? false}
      selected={props.selected ?? false}
      onToggleSelect={props.onToggleSelect}
      onRequestEnterSelection={props.onRequestEnterSelection}
      extraMenuItems={props.extraMenuItems}
      onCoverAspectRatioChange={props.onCoverAspectRatioChange}
      recommendationContext={props.recommendationContext}
      onRecommendationOpenReader={props.onRecommendationOpenReader}
      onRecommendationOpenDetails={props.onRecommendationOpenDetails}
      onRecommendationFavorite={props.onRecommendationFavorite}
    />
  );
}
