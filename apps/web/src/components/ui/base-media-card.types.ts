import type { JSX } from '@solidjs/web'
import type { RecommendationItemType, RecommendationScene } from '@/types/recommendation'
import type { MenuItem } from '@/components/ui/unified-menu'

export type BaseMediaCardType = RecommendationItemType

export type MediaCardRecommendationContext = {
  scene: RecommendationScene
  seedEntityType?: RecommendationItemType
  seedEntityId?: string
}

export interface BaseMediaCardProps {
  id: string
  title: string
  thumbnailId: string
  thumbnailAssetId?: number
  thumbnailUrl?: string
  tags?: string
  summary?: string
  pagecount: number
  progress?: number
  isnew?: boolean
  isfavorite?: boolean
  type: BaseMediaCardType
  index?: number
  badge?: JSX.Element
  extraBadge?: JSX.Element
  detailsLabel?: string
  pagesLabel?: string
  detailPath?: string
  readerPath?: string
  priority?: boolean
  hideMetaOnMobile?: boolean
  disableContentVisibility?: boolean
  coverHeight?: number
  surfaceClassName?: string
  onDownload?: () => void
  canDownload?: boolean
  onAddToCategory?: () => void
  hideDownloadAction?: boolean
  disableFavorite?: boolean
  disableEdit?: boolean
  disableDelete?: boolean
  disableReadStatus?: boolean
  onFavoriteToggle?: (id: string, isFavorite: boolean) => Promise<boolean>
  selectable?: boolean
  selectionMode?: boolean
  selected?: boolean
  onToggleSelect?: (selected: boolean) => void
  onRequestEnterSelection?: () => void
  extraMenuItems?: MenuItem[]
  onCoverAspectRatioChange?: (aspectRatio: number) => void
  recommendationContext?: MediaCardRecommendationContext
  onRecommendationOpenReader?: (itemType: RecommendationItemType, itemId: string) => void
  onRecommendationOpenDetails?: (itemType: RecommendationItemType, itemId: string) => void
  onRecommendationFavorite?: (itemType: RecommendationItemType, itemId: string) => void
}
