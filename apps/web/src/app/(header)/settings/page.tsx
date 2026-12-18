import { createSignal, createTrackedEffect } from 'solid-js';
import { clientOnly } from '@solidjs/web';
import { Card, CardHeader, CardTitle, CardContent } from '@/components/ui/card';
import { Skeleton } from '@/components/ui/skeleton';
import { logger } from '@/lib/utils/logger';
import { LayoutGrid, Heart, BookOpen, FileText, Database } from '@lucide/solid';
import { useLanguage } from '@/contexts/LanguageContext';
import { useAuth } from '@/contexts/AuthContext';
import { UserStatsService, UserStats, ReadingTrendItem } from '@/lib/services/user-stats-service';
import { StatsCard } from '@/components/dashboard/StatsCard';
import { RecentActivity } from '@/components/dashboard/RecentActivity';
import { SettingsPageWrapper } from '@/components/settings/SettingsPageWrapper';
import { Archive } from '@/types/archive';
import { loadChunkWithRecovery } from '@/lib/utils/chunk-load-recovery';

const ReadingTrendChart = clientOnly(
  () => loadChunkWithRecovery(() => import('@/components/dashboard/ReadingTrendChart')),
  {
    export: 'ReadingTrendChart',
    lazy: true,
  }
);

export default function SettingsPage() {
  const { t } = useLanguage();
  const auth = useAuth();

  const [loading, setLoading] = createSignal(true);
  const [stats, setStats] = createSignal<UserStats | null>(null);
  const [trend, setTrend] = createSignal<ReadingTrendItem[]>([]);
  const [recentRead, setRecentRead] = createSignal<Archive[]>([]);
  const [recentFavorites, setRecentFavorites] = createSignal<Archive[]>([]);

  const loadDashboardData = async (isAuthenticated: boolean) => {
    if (!isAuthenticated) {
      setLoading(false);
      return;
    }

    try {
      setLoading(true);
      // 并行加载所有数据
      const [statsData, trendData, activityData] = await Promise.all([
        UserStatsService.getStats(),
        UserStatsService.getReadingTrend(30),
        UserStatsService.getRecentActivity(5)
      ]);

      setStats(statsData);
      setTrend(trendData);
      setRecentRead(activityData.recentRead);
      setRecentFavorites(activityData.recentFavorites);
    } catch (error) {
      logger.apiError('load dashboard data', error);
    } finally {
      setLoading(false);
    }
  };

  createTrackedEffect(() => {
    const isAuthenticated = auth.isAuthenticated;
    if (typeof window !== 'undefined') {
      void loadDashboardData(isAuthenticated);
    }
  });

  return (
    <SettingsPageWrapper
      title={t('settings.overview')}
      description={t('settings.overviewDescription')}
      icon={<LayoutGrid class="w-5 h-5" />}
      requireAuth={false}
    >
      <div class="space-y-6">
        <div class="grid gap-4 grid-cols-2 lg:grid-cols-4">
          <StatsCard
            title={t('dashboard.favorites')}
            value={stats()?.favoriteCount ?? 0}
            icon={<Heart class="w-5 h-5" />}
            loading={loading()}
          />
          <StatsCard
            title={t('dashboard.readArchives')}
            value={stats()?.readCount ?? 0}
            icon={<BookOpen class="w-5 h-5" />}
            loading={loading()}
          />
          <StatsCard
            title={t('dashboard.totalPagesRead')}
            value={stats()?.totalPagesRead ?? 0}
            icon={<FileText class="w-5 h-5" />}
            loading={loading()}
          />
          <StatsCard
            title={t('dashboard.totalArchives')}
            value={stats()?.totalArchives ?? 0}
            icon={<Database class="w-5 h-5" />}
            loading={loading()}
          />
        </div>

        <ReadingTrendChart
          data={trend()}
          loading={loading()}
          fallback={
            <Card>
              <CardHeader>
                <CardTitle class="flex items-center gap-2">
                  <Skeleton class="h-5 w-36" />
                </CardTitle>
              </CardHeader>
              <CardContent>
                <Skeleton class="h-[200px] w-full" />
              </CardContent>
            </Card>
          }
        />

        <RecentActivity
          recentRead={recentRead()}
          recentFavorites={recentFavorites()}
          loading={loading()}
        />
      </div>
    </SettingsPageWrapper>
  );
}
