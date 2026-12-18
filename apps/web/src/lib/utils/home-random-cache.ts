import type { Archive } from '@/types/archive';
import type { Tankoubon } from '@/types/tankoubon';

export type HomeRandomRecommendationItem = Archive | Tankoubon;

const homeRandomRecommendationsCache = new Map<string, HomeRandomRecommendationItem[]>();
let cacheGeneration = 0;

export function getCachedHomeRandomRecommendations(key: string): HomeRandomRecommendationItem[] | undefined {
  return homeRandomRecommendationsCache.get(key);
}

export function setCachedHomeRandomRecommendations(key: string, items: HomeRandomRecommendationItem[]): void {
  homeRandomRecommendationsCache.set(key, items);
}

export function getHomeRandomRecommendationsCacheGeneration(): number {
  return cacheGeneration;
}

export function clearHomeRandomRecommendationsCache(): void {
  homeRandomRecommendationsCache.clear();
  cacheGeneration += 1;
}
