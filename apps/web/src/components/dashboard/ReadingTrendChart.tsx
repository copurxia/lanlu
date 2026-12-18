import { createMemo, createSignal, For, onSettled, Show } from 'solid-js';
import { Card, CardContent, CardHeader, CardTitle } from '@/components/ui/card';
import { Skeleton } from '@/components/ui/skeleton';
import { TrendingUp } from '@lucide/solid';
import { useLanguage } from '@/contexts/LanguageContext';
import type { ReadingTrendItem } from '@/lib/services/user-stats-service';

interface ReadingTrendChartProps {
  data: ReadingTrendItem[];
  loading?: boolean;
}

const CHART_HEIGHT = 200;
const MARGIN = { top: 10, right: 20, bottom: 60, left: 44 };

function getYAxisTicks(maxValue: number): number[] {
  if (!Number.isFinite(maxValue) || maxValue <= 0) return [0, 1];
  const targetTicks = 4;
  const rawStep = maxValue / targetTicks;
  const magnitude = Math.pow(10, Math.floor(Math.log10(rawStep || 1)));
  const residual = rawStep / magnitude;
  const normalizedStep = residual <= 1 ? 1 : residual <= 2 ? 2 : residual <= 5 ? 5 : 10;
  const step = Math.max(1, Math.ceil(normalizedStep * magnitude));
  const top = Math.ceil(maxValue / step) * step;
  const ticks: number[] = [];
  for (let value = 0; value <= top; value += step) {
    ticks.push(value);
  }
  if (ticks.length < 2) ticks.push(top || 1);
  return ticks;
}

function parseDateParts(dateStr: string): { year: number; month: number; day: number } | null {
  const trimmed = String(dateStr || '').trim();
  if (!trimmed) return null;
  const match = /^(\d{4})-(\d{1,2})-(\d{1,2})/.exec(trimmed);
  if (match) {
    const year = Number(match[1]);
    const month = Number(match[2]);
    const day = Number(match[3]);
    if (month >= 1 && month <= 12 && day >= 1 && day <= 31) {
      return { year, month, day };
    }
    return null;
  }
  const parsed = new Date(trimmed);
  if (Number.isNaN(parsed.getTime())) return null;
  return { year: parsed.getFullYear(), month: parsed.getMonth() + 1, day: parsed.getDate() };
}

function dateSortKey(dateStr: string): number {
  const parts = parseDateParts(dateStr);
  if (!parts) return Number.MAX_SAFE_INTEGER;
  return parts.year * 10000 + parts.month * 100 + parts.day;
}

function buildMonotonePath(points: Array<[number, number]>): string {
  if (points.length === 0) return '';
  if (points.length === 1) return `M ${points[0][0]} ${points[0][1]}`;

  const count = points.length;
  const dx: number[] = [];
  const slopes: number[] = [];
  for (let i = 0; i < count - 1; i += 1) {
    const deltaX = points[i + 1][0] - points[i][0];
    const deltaY = points[i + 1][1] - points[i][1];
    dx.push(deltaX);
    slopes.push(deltaX === 0 ? 0 : deltaY / deltaX);
  }

  const tangents: number[] = new Array(count);
  tangents[0] = slopes[0];
  tangents[count - 1] = slopes[count - 2];

  for (let i = 1; i < count - 1; i += 1) {
    if (slopes[i - 1] * slopes[i] <= 0) {
      tangents[i] = 0;
    } else {
      const w1 = 2 * dx[i] + dx[i - 1];
      const w2 = dx[i] + 2 * dx[i - 1];
      tangents[i] = (w1 + w2) / (w1 / slopes[i - 1] + w2 / slopes[i]);
    }
  }

  let path = `M ${points[0][0]} ${points[0][1]}`;
  for (let i = 0; i < count - 1; i += 1) {
    const [x0, y0] = points[i];
    const [x1, y1] = points[i + 1];
    const h = dx[i];
    const cp1x = x0 + h / 3;
    const cp1y = y0 + (tangents[i] * h) / 3;
    const cp2x = x1 - h / 3;
    const cp2y = y1 - (tangents[i + 1] * h) / 3;
    path += ` C ${cp1x} ${cp1y}, ${cp2x} ${cp2y}, ${x1} ${y1}`;
  }
  return path;
}

export function ReadingTrendChart(props: ReadingTrendChartProps) {
  const { t } = useLanguage();
  const loading = () => props.loading ?? false;
  const data = () => props.data ?? [];
  // 接口按日期倒序返回，图表按时间从左到右（旧 -> 新）展示
  const sortedData = createMemo(() =>
    data()
      .slice()
      .sort((a, b) => dateSortKey(a.date) - dateSortKey(b.date))
  );

  const [chartWidth, setChartWidth] = createSignal(600);
  const [activeIndex, setActiveIndex] = createSignal<number | null>(null);
  let chartRef: HTMLDivElement | undefined;

  onSettled(() => {
    const el = chartRef;
    if (!el) return;
    const update = () => {
      const width = el.getBoundingClientRect().width;
      if (width > 0) setChartWidth(Math.floor(width));
    };
    update();
    if (typeof ResizeObserver === 'undefined') {
      window.addEventListener('resize', update);
      return () => window.removeEventListener('resize', update);
    }
    const observer = new ResizeObserver(update);
    observer.observe(el);
    return () => observer.disconnect();
  });

  // 格式化日期显示
  const formatDate = (dateStr: string) => {
    const parts = parseDateParts(dateStr);
    if (!parts) return '';
    const date = new Date(parts.year, parts.month - 1, parts.day);
    return date.toLocaleDateString('zh-CN', { month: 'short', day: 'numeric' });
  };

  // 格式化X轴标签（稀疏显示，避免拥挤）
  const formatXAxisTick = (dateStr: string) => {
    const parts = parseDateParts(dateStr);
    if (!parts) return '';
    return `${parts.month}/${parts.day}`;
  };

  // 计算总阅读量
  const totalReads = createMemo(() => sortedData().reduce((sum, item) => sum + item.count, 0));

  // 计算平均阅读量
  const avgReads = createMemo(() => {
    const list = sortedData();
    return list.length > 0 ? Math.round((totalReads() / list.length) * 10) / 10 : 0;
  });

  const mostActiveDay = createMemo(() =>
    sortedData().reduce(
      (max, item) => (item.count >= max.count ? item : max),
      { date: '', count: 0 } as ReadingTrendItem
    )
  );

  const maxCount = createMemo(() =>
    sortedData().length > 0 ? Math.max(...sortedData().map((item) => item.count)) : 0
  );

  const chart = createMemo(() => {
    const list = sortedData();
    const width = Math.max(1, chartWidth());
    const plotWidth = Math.max(0, width - MARGIN.left - MARGIN.right);
    const plotHeight = Math.max(0, CHART_HEIGHT - MARGIN.top - MARGIN.bottom);
    const ticks = getYAxisTicks(list.length > 0 ? Math.max(...list.map((item) => item.count)) : 0);
    const yMax = ticks[ticks.length - 1] || 1;
    const count = list.length;

    const xFor = (index: number) =>
      count <= 1 ? MARGIN.left + plotWidth / 2 : MARGIN.left + (index / (count - 1)) * plotWidth;
    const yFor = (value: number) =>
      MARGIN.top + plotHeight - (Math.max(0, value) / yMax) * plotHeight;

    const points = list.map((item, index) => ({
      item,
      index,
      x: xFor(index),
      y: yFor(item.count),
    }));

    const path = buildMonotonePath(points.map((point) => [point.x, point.y]));

    const maxLabels = Math.max(2, Math.floor(plotWidth / 48));
    const step = Math.max(1, Math.ceil(count / maxLabels));
    const xTickIndices: number[] = [];
    for (let index = 0; index < count; index += step) {
      xTickIndices.push(index);
    }
    if (count > 0 && xTickIndices[xTickIndices.length - 1] !== count - 1) {
      xTickIndices.push(count - 1);
    }

    return { plotWidth, plotHeight, ticks, yMax, points, path, xTickIndices };
  });

  const yForTick = (tick: number) => {
    const { plotHeight, yMax } = chart();
    return MARGIN.top + plotHeight - (tick / yMax) * plotHeight;
  };

  const activePoint = createMemo(() => {
    const index = activeIndex();
    if (index == null) return undefined;
    const points = chart().points;
    return index >= 0 && index < points.length ? points[index] : undefined;
  });

  const handleMouseMove = (event: { clientX: number; currentTarget: SVGRectElement }) => {
    const rect = event.currentTarget.getBoundingClientRect();
    if (!rect.width) return;
    const ratio = Math.max(0, Math.min(1, (event.clientX - rect.left) / rect.width));
    const count = sortedData().length;
    if (count === 0) return;
    const nextIndex = count <= 1 ? 0 : Math.round(ratio * (count - 1));
    setActiveIndex(nextIndex);
  };

  return (
    <Show
      when={!loading()}
      fallback={
        <Card>
          <CardHeader>
            <CardTitle class="flex items-center gap-2">
              <TrendingUp class="w-5 h-5" />
              <Skeleton class="h-5 w-24" />
            </CardTitle>
          </CardHeader>
          <CardContent>
            <Skeleton class="h-[200px] w-full" />
          </CardContent>
        </Card>
      }
    >
      <Card>
        <CardHeader>
          <CardTitle class="flex items-center gap-2">
            <TrendingUp class="w-5 h-5" />
            {t('dashboard.readingTrend')}
          </CardTitle>
          {sortedData().length > 0 && (
            <div class="text-sm text-muted-foreground">
              {t('dashboard.lastNDays', { days: sortedData().length })} · {t('dashboard.totalRead')}: {totalReads()} · {t('dashboard.avgRead')}: {avgReads()}
            </div>
          )}
        </CardHeader>
        <CardContent>
          {sortedData().length > 0 ? (
            <>
              <div ref={(el) => { chartRef = el; }} class="relative w-full" style={{ height: `${CHART_HEIGHT}px` }}>
                <svg
                  width="100%"
                  height={CHART_HEIGHT}
                  viewBox={`0 0 ${Math.max(1, chartWidth())} ${CHART_HEIGHT}`}
                  class="block w-full"
                >
                  {/* Cartesian grid */}
                  <For each={chart().ticks}>
                    {(tick) => (
                      <line
                        x1={MARGIN.left}
                        x2={MARGIN.left + chart().plotWidth}
                        y1={yForTick(tick)}
                        y2={yForTick(tick)}
                        class="stroke-muted"
                        stroke-dasharray="3 3"
                      />
                    )}
                  </For>
                  <For each={chart().xTickIndices}>
                    {(tickIndex) => (
                      <line
                        x1={chart().points[tickIndex]?.x ?? MARGIN.left}
                        x2={chart().points[tickIndex]?.x ?? MARGIN.left}
                        y1={MARGIN.top}
                        y2={MARGIN.top + chart().plotHeight}
                        class="stroke-muted"
                        stroke-dasharray="3 3"
                      />
                    )}
                  </For>

                  {/* Axes */}
                  <line
                    x1={MARGIN.left}
                    x2={MARGIN.left}
                    y1={MARGIN.top}
                    y2={MARGIN.top + chart().plotHeight}
                    class="stroke-muted"
                  />
                  <line
                    x1={MARGIN.left}
                    x2={MARGIN.left + chart().plotWidth}
                    y1={MARGIN.top + chart().plotHeight}
                    y2={MARGIN.top + chart().plotHeight}
                    class="stroke-muted"
                  />

                  {/* Y Axis ticks */}
                  <For each={chart().ticks}>
                    {(tick) => (
                      <text
                        x={MARGIN.left - 8}
                        y={yForTick(tick)}
                        class="text-xs"
                        fill="hsl(var(--muted-foreground))"
                        text-anchor="end"
                        dominant-baseline="middle"
                      >
                        {tick}
                      </text>
                    )}
                  </For>

                  {/* X Axis ticks */}
                  <For each={chart().xTickIndices}>
                    {(tickIndex) => {
                      const point = () => chart().points[tickIndex];
                      const labelY = () => MARGIN.top + chart().plotHeight + 16;
                      return (
                        <>
                          <line
                            x1={point()?.x ?? MARGIN.left}
                            x2={point()?.x ?? MARGIN.left}
                            y1={MARGIN.top + chart().plotHeight}
                            y2={MARGIN.top + chart().plotHeight + 5}
                            class="stroke-muted"
                          />
                          <text
                            x={point()?.x ?? MARGIN.left}
                            y={labelY()}
                            class="text-xs"
                            fill="hsl(var(--muted-foreground))"
                            text-anchor="end"
                            transform={`rotate(-45 ${point()?.x ?? MARGIN.left} ${labelY()})`}
                          >
                            {formatXAxisTick(point()?.item.date ?? '')}
                          </text>
                        </>
                      );
                    }}
                  </For>

                  {/* Line */}
                  <path
                    d={chart().path}
                    fill="none"
                    stroke="hsl(var(--primary))"
                    stroke-width="2"
                    stroke-linecap="round"
                    stroke-linejoin="round"
                  />

                  {/* Dots */}
                  <For each={chart().points}>
                    {(point) => (
                      <circle
                        cx={point.x}
                        cy={point.y}
                        r={activeIndex() === point.index ? 5 : 3}
                        fill="hsl(var(--primary))"
                      />
                    )}
                  </For>

                  {/* Active cursor */}
                  {activePoint() ? (
                    <line
                      x1={activePoint()!.x}
                      x2={activePoint()!.x}
                      y1={MARGIN.top}
                      y2={MARGIN.top + chart().plotHeight}
                      stroke="hsl(var(--muted-foreground))"
                      stroke-opacity="0.4"
                      stroke-dasharray="3 3"
                    />
                  ) : null}

                  {/* Hover capture area */}
                  <rect
                    x={MARGIN.left}
                    y={MARGIN.top}
                    width={chart().plotWidth}
                    height={chart().plotHeight}
                    fill="transparent"
                    onMouseMove={(event) => handleMouseMove(event)}
                    onMouseLeave={() => setActiveIndex(null)}
                  />
                </svg>

                <Show when={activePoint()} keyed>
                  {(point) => (
                    <div
                      class="pointer-events-none absolute z-10 bg-background border border-border rounded-lg p-2 shadow-lg"
                      style={{
                        left: `${(point.x / Math.max(1, chartWidth())) * 100}%`,
                        top: `${(point.y / CHART_HEIGHT) * 100}%`,
                        transform: 'translate(-50%, -110%)',
                      }}
                    >
                      <p class="text-sm font-medium">{formatDate(String(point.item.date || ''))}</p>
                      <p class="text-sm text-primary">
                        {t('dashboard.readCount')}: <span class="font-semibold">{point.item.count}</span>
                      </p>
                    </div>
                  )}
                </Show>
              </div>

              {/* 统计信息 */}
              <div class="mt-4 flex items-center justify-between">
                {/* 趋势分析 */}
                <div class="text-xs text-muted-foreground">
                  <span>{t('dashboard.mostActiveDay')}: {mostActiveDay().count > 0 ? formatDate(mostActiveDay().date) : t('dashboard.none')}</span>
                  <span class="ml-3">{t('dashboard.daysWithReads')}: {sortedData().filter(item => item.count > 0).length}/{sortedData().length}</span>
                </div>

                {/* 最高阅读量 */}
                <div class="text-xs text-muted-foreground">
                  Max: {maxCount()}
                </div>
              </div>
            </>
          ) : (
            <div class="h-[200px] flex items-center justify-center text-muted-foreground">
              {t('dashboard.noTrendData')}
            </div>
          )}
        </CardContent>
      </Card>
    </Show>
  );
}
