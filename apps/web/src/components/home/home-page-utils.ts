import {
  DEFAULT_HOME_VIEW_MODE,
  DEFAULT_SEARCH_SORT_BY,
  HOME_VIEW_MODE_STORAGE_KEY,
  type HomeViewMode,
  normalizeHomeViewMode,
} from '@/lib/utils/constants';
import {
  DEFAULT_SCROLLABLE_CARD_COVER_ASPECT_RATIO,
  getScrollableCardWidth,
} from '@/hooks/use-scrollable-card-cover-height';
import type { Archive } from '@/types/archive';
import type { Tankoubon } from '@/types/tankoubon';

export type HomeViewSurface = 'archive-feed-continuous' | 'archive-feed-paged' | 'home-category-rows';

export const CATEGORY_ROWS_PLACEHOLDER_COUNT = 3;
export const CARD_TEXT_PLACEHOLDER_HEIGHT = 52;
export const CATEGORY_ROW_HEADER_HEIGHT = 40;
export const RANDOM_SECTION_HEADER_HEIGHT = 56;
export const ROW_SECTION_GAP_HEIGHT = 24;

export type HomeSkeletonMetrics = {
  skeletonRowHeight: number;
  categoryRowPlaceholderMinHeight: string;
  categoryRowsPlaceholderMinHeight: string;
  randomRecommendationsPlaceholderMinHeight: string;
};

export function resolveHomeViewSurface(mode: HomeViewMode, isHomeLanding: boolean): HomeViewSurface {
  if (mode === 'category-rows' && isHomeLanding) return 'home-category-rows';
  if (mode === 'masonry' || mode === 'tweet' || mode === 'channel') return 'archive-feed-continuous';
  return 'archive-feed-paged';
}

export function getStoredHomeViewMode(): HomeViewMode {
  if (typeof window === 'undefined') {
    return DEFAULT_HOME_VIEW_MODE;
  }
  return normalizeHomeViewMode(window.localStorage.getItem(HOME_VIEW_MODE_STORAGE_KEY));
}

export function isAbortLikeError(err: unknown): boolean {
  if (typeof err !== 'object' || err === null) {
    return false;
  }

  const record = err as { name?: unknown; code?: unknown; message?: unknown };
  return (
    record.name === 'AbortError' ||
    record.name === 'CanceledError' ||
    record.code === 'ERR_CANCELED' ||
    record.message === 'canceled'
  );
}

export function mergeHomeArchiveItems(
  current: Array<Archive | Tankoubon>,
  incoming: Array<Archive | Tankoubon>
): Array<Archive | Tankoubon> {
  const merged = [...current];
  const keySet = new Set(
    current.map((item) =>
      item && 'tankoubon_id' in item ? `tankoubon:${item.tankoubon_id}` : `archive:${item.arcid}`
    )
  );
  for (const item of incoming) {
    const key = item && 'tankoubon_id' in item ? `tankoubon:${item.tankoubon_id}` : `archive:${item.arcid}`;
    if (keySet.has(key)) continue;
    keySet.add(key);
    merged.push(item);
  }
  return merged;
}

export type HomeUrlState = {
  query: string;
  sortBy: string;
  sortOrder: string;
  newonly: boolean;
  untaggedonly: boolean;
  favoriteonly: boolean;
  dateFrom: string;
  dateTo: string;
  groupByTanks: boolean;
  categoryId: string;
  page: number;
  continuous: boolean;
};

export function buildHomeUrl(state: HomeUrlState, overrideCategoryId?: string): string {
  const params = new URLSearchParams();
  const query = state.query;
  const categoryIdValue = overrideCategoryId !== undefined ? overrideCategoryId : state.categoryId;
  if (query) params.set('q', query);
  if (state.sortBy !== DEFAULT_SEARCH_SORT_BY) params.set('sortby', state.sortBy);
  if (state.sortOrder !== 'desc') params.set('order', state.sortOrder);
  if (state.newonly) params.set('newonly', 'true');
  if (state.untaggedonly) params.set('untaggedonly', 'true');
  if (state.favoriteonly) params.set('favoriteonly', 'true');
  if (state.dateFrom) params.set('date_from', state.dateFrom);
  if (state.dateTo) params.set('date_to', state.dateTo);
  if (!query && categoryIdValue && categoryIdValue !== 'all') params.set('category_id', categoryIdValue);
  params.set('groupby_tanks', state.groupByTanks ? 'true' : 'false');
  if (!state.continuous && state.page > 0) params.set('page', state.page.toString());
  const queryString = params.toString();
  return queryString ? `/?${queryString}` : '/';
}

export function computeHomeSkeletonMetrics(windowWidth: number): HomeSkeletonMetrics {
  const cardWidth = getScrollableCardWidth(windowWidth || 1280);
  const coverHeight = Math.round(cardWidth / DEFAULT_SCROLLABLE_CARD_COVER_ASPECT_RATIO);
  const skeletonRowHeight = coverHeight + CARD_TEXT_PLACEHOLDER_HEIGHT;
  return {
    skeletonRowHeight,
    categoryRowPlaceholderMinHeight: `${CATEGORY_ROW_HEADER_HEIGHT + skeletonRowHeight}px`,
    categoryRowsPlaceholderMinHeight: `${CATEGORY_ROWS_PLACEHOLDER_COUNT * (CATEGORY_ROW_HEADER_HEIGHT + skeletonRowHeight + ROW_SECTION_GAP_HEIGHT)}px`,
    randomRecommendationsPlaceholderMinHeight: `${RANDOM_SECTION_HEADER_HEIGHT + skeletonRowHeight}px`,
  };
}
