import { createMemo } from 'solid-js';
import { Tankoubon } from '@/types/tankoubon';
import { BaseMediaCard } from '@/components/ui/base-media-card';
import { Badge } from '@/components/ui/badge';
import { BookOpen } from '@lucide/solid';
import { FavoriteService } from '@/lib/services/favorite-service';
import { useLanguage } from '@/contexts/LanguageContext';
import { getCoverAssetId } from '@/lib/utils/archive-assets';
import type { RecommendationItemType, RecommendationScene } from '@/types/recommendation';

interface TankoubonCardProps {
  tankoubon: Tankoubon;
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

export function TankoubonCard(props: TankoubonCardProps) {
  const { t } = useLanguage();
  const firstArchiveId = createMemo(() => props.tankoubon.children?.[0]);
  const coverAssetId = createMemo(() => getCoverAssetId(props.tankoubon) ?? 0);

  const handleFavoriteToggle = async (id: string, isFavorite: boolean) => {
    const success = await FavoriteService.setFavorite('tankoubon', id, !isFavorite);
    if (success) props.onFavoriteChange?.();
    return success;
  };

  return (
    <BaseMediaCard
      id={props.tankoubon.tankoubon_id}
      title={props.tankoubon.title}
      thumbnailId={firstArchiveId() || ''}
      thumbnailAssetId={coverAssetId()}
      tags={props.tankoubon.tags}
      summary={props.tankoubon.description}
      pagecount={props.tankoubon.pagecount || 0}
      progress={props.tankoubon.progress}
      isnew={props.tankoubon.isnew}
      isfavorite={props.tankoubon.isfavorite}
      type="tankoubon"
      priority={props.priority ?? false}
      disableContentVisibility={props.disableContentVisibility ?? false}
      coverHeight={props.coverHeight}
      surfaceClassName={props.surfaceClassName}
      detailsLabel={t('common.details')}
      pagesLabel={t('tankoubon.totalPages').replace('{count}', String(props.tankoubon.pagecount || 0))}
      badge={
        <Badge class="bg-primary">
          <BookOpen class="w-3 h-3 mr-1" />
          {t('tankoubon.collection')}
        </Badge>
      }
      extraBadge={
        <Badge class="bg-black/70 text-white">
          {props.tankoubon.archive_count || 0} {t('tankoubon.archives')}
        </Badge>
      }
      onFavoriteToggle={handleFavoriteToggle}
      selectable={props.selectable ?? false}
      selectionMode={props.selectionMode ?? false}
      selected={props.selected ?? false}
      onToggleSelect={props.onToggleSelect}
      onRequestEnterSelection={props.onRequestEnterSelection}
      onCoverAspectRatioChange={props.onCoverAspectRatioChange}
      recommendationContext={props.recommendationContext}
      onRecommendationOpenReader={props.onRecommendationOpenReader}
      onRecommendationOpenDetails={props.onRecommendationOpenDetails}
      onRecommendationFavorite={props.onRecommendationFavorite}
    />
  );
}
