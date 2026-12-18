import type { MediaCardRecommendationContext } from '@/components/ui/base-media-card.types'
import type { RecommendationItemType } from '@/types/recommendation'

type RecommendationHandler = (itemType: RecommendationItemType, itemId: string) => void

type UseRecommendationTrackerOptions = {
  id: string
  type: RecommendationItemType
  recommendationContext?: MediaCardRecommendationContext
  onOpenReader?: RecommendationHandler
  onOpenDetails?: RecommendationHandler
  onFavorite?: RecommendationHandler
}

export function useRecommendationTracker(options: UseRecommendationTrackerOptions) {
  const trackingEnabled = () => Boolean(options.recommendationContext)

  const trackOpenReader = () => {
    if (!trackingEnabled()) return
    options.onOpenReader?.(options.type, options.id)
  }

  const trackOpenDetails = () => {
    if (!trackingEnabled()) return
    options.onOpenDetails?.(options.type, options.id)
  }

  const trackFavorite = () => {
    if (!trackingEnabled()) return
    options.onFavorite?.(options.type, options.id)
  }

  return {
    get trackingEnabled() {
      return trackingEnabled()
    },
    trackOpenReader,
    trackOpenDetails,
    trackFavorite,
  }
}
