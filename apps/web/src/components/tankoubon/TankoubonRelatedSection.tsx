import { Show } from 'solid-js';
import { RecommendationCardRow } from '@/components/recommendations/RecommendationCardRow';
import { useLanguage } from '@/contexts/LanguageContext';
import { RecommendationService } from '@/lib/services/recommendation-service';
import { logger } from '@/lib/utils/logger';
import type { Tankoubon } from '@/types/tankoubon';
import type { RecommendationItemType } from '@/types/recommendation';

export type TankoubonRelatedSectionProps = {
  tankoubonId: string;
  relatedLoading: boolean;
  relatedTankoubons: Tankoubon[];
};

export function TankoubonRelatedSection(props: TankoubonRelatedSectionProps) {
  const langCtx = useLanguage();
  const t = langCtx.t;

  const trackRelatedInteraction = async (
    interactionType: 'click' | 'open_reader' | 'favorite',
    itemType: RecommendationItemType,
    itemId: string
  ) => {
    try {
      await RecommendationService.recordInteraction({
        scene: 'tankoubon_related',
        seed_entity_type: 'tankoubon',
        seed_entity_id: props.tankoubonId,
        item_type: itemType,
        item_id: itemId,
        interaction_type: interactionType,
      });
    } catch (error) {
      logger.apiError(`track tankoubon related ${interactionType}`, error);
    }
  };

  return (
    <Show when={props.relatedLoading || props.relatedTankoubons.length > 0}>
      <section class="mt-8 rounded-2xl border-none bg-transparent p-0 shadow-none dark:bg-transparent min-w-0">
        <div class="mb-4">
          <h2 class="text-lg font-semibold">{t('tankoubon.relatedTitle')}</h2>
          <p class="text-sm text-muted-foreground">{t('tankoubon.relatedDescription')}</p>
        </div>

        {props.relatedLoading ? (
          <div class="flex min-h-32 items-center justify-center">
            <p class="text-sm text-muted-foreground">{t('common.loading')}</p>
          </div>
        ) : props.relatedTankoubons.length > 0 ? (
          <RecommendationCardRow
            items={props.relatedTankoubons}
            scene="tankoubon_related"
            seedEntityType="tankoubon"
            seedEntityId={props.tankoubonId}
            cardSurfaceClassName="border-none shadow-none bg-transparent"
            onOpenReader={(itemType, itemId) => {
              void trackRelatedInteraction('open_reader', itemType, itemId);
            }}
            onOpenDetails={(itemType, itemId) => {
              void trackRelatedInteraction('click', itemType, itemId);
            }}
            onFavorite={(itemType, itemId) => {
              void trackRelatedInteraction('favorite', itemType, itemId);
            }}
          />
        ) : (
          <p class="text-sm text-muted-foreground">{t('tankoubon.noRelated')}</p>
        )}
      </section>
    </Show>
  );
}
