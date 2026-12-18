import { createMemo, createSignal, createTrackedEffect, For, onSettled } from 'solid-js';
import { cn } from '@/lib/utils/utils';
import { loadChunkWithRecovery } from '@/lib/utils/chunk-load-recovery';

export type WordCloudItem = {
  id: string;
  text: string;
  weight: number;
  meta?: unknown;
};

type LayoutWord = {
  id: string;
  text: string;
  count: number;
  size: number;
  x: number;
  y: number;
  rotate: number;
  meta?: unknown;
};

type D3CloudLayout = {
  size: (value: [number, number]) => D3CloudLayout;
  words: (value: LayoutWord[]) => D3CloudLayout;
  padding: (value: number) => D3CloudLayout;
  rotate: (value: () => number) => D3CloudLayout;
  font: (value: string) => D3CloudLayout;
  fontWeight: (value: () => number) => D3CloudLayout;
  fontSize: (value: (word: LayoutWord) => number) => D3CloudLayout;
  spiral: (value: string) => D3CloudLayout;
  on: (event: 'end', handler: (result: LayoutWord[]) => void) => D3CloudLayout;
  start: () => void;
  stop: () => void;
};

type Props = {
  items: WordCloudItem[];
  onWordClick?: (meta: unknown) => void;
  class?: string;
  ariaLabel?: string;
  maxWords?: number;
};

function stableHash(input: string): number {
  let hash = 2166136261;
  for (let i = 0; i < input.length; i++) {
    hash ^= input.charCodeAt(i);
    hash = Math.imul(hash, 16777619);
  }
  return hash >>> 0;
}

const palette = [
  '#b45309',
  '#c2410c',
  '#be123c',
  '#a21caf',
  '#7c3aed',
  '#2563eb',
  '#0ea5e9',
  '#059669',
  '#16a34a',
  '#a16207',
];

function getColor(key: string): string {
  const idx = stableHash(key) % palette.length;
  return palette[idx];
}

function clamp(value: number, min: number, max: number): number {
  return Math.max(min, Math.min(max, value));
}

function computeCloudHeight(width: number, wordCount: number): number {
  const base = width * 0.62;
  const extra = Math.log2(wordCount + 1) * 48;
  return clamp(Math.round(base + extra), 220, 680);
}

function createFontScale(weights: number[], wordCount: number, width: number, height: number) {
  const filtered = weights.filter((w) => Number.isFinite(w) && w > 0);
  const min = Math.min(...filtered, 1);
  const max = Math.max(...filtered, 1);

  const areaFactor = clamp(Math.sqrt((width * height) / (420 * 320)), 0.8, 1.2);
  const crowdFactor = wordCount > 120 ? 0.72 : wordCount > 70 ? 0.82 : wordCount > 30 ? 0.92 : 1;
  const sparseFactor = wordCount < 6 ? 1.28 : wordCount < 12 ? 1.15 : 1;

  const baseMin = wordCount > 120 ? 10 : wordCount > 70 ? 11 : 12;
  const baseMax = wordCount < 6 ? 96 : wordCount < 12 ? 76 : wordCount < 30 ? 60 : wordCount < 70 ? 48 : 40;

  const minPx = Math.max(10, Math.round(baseMin * areaFactor * crowdFactor));
  const maxPx = Math.max(minPx + 8, Math.round(baseMax * areaFactor * crowdFactor * sparseFactor));

  if (min === max) return () => Math.round((minPx + maxPx) / 2);

  return (w: number) => {
    const v = Math.max(min, Math.min(max, w));
    const t = (Math.log(v) - Math.log(min)) / (Math.log(max) - Math.log(min));
    return Math.round(minPx + t * (maxPx - minPx));
  };
}

export function WordCloud(props: Props) {
  let containerRef: HTMLDivElement | undefined;
  const [width, setWidth] = createSignal(420);
  const [words, setWords] = createSignal<LayoutWord[]>([]);
  const [hoveredWordId, setHoveredWordId] = createSignal<string | null>(null);

  const maxWords = () => props.maxWords ?? 200;

  const prepared = createMemo(() => {
    return props.items
      .filter((i) => i && i.text && Number.isFinite(i.weight) && i.weight > 0)
      .sort((a, b) => b.weight - a.weight)
      .slice(0, maxWords());
  });

  const height = createMemo(() => computeCloudHeight(width(), prepared().length));

  onSettled(() => {
    const el = containerRef;
    if (!el) return;
    if (typeof ResizeObserver === 'undefined') return;

    const observer = new ResizeObserver((entries) => {
      const rect = entries[0]?.contentRect;
      if (!rect) return;
      const next = Math.max(260, Math.floor(rect.width));
      setWidth(next);
    });
    observer.observe(el);
    return () => observer.disconnect();
  });

  createTrackedEffect(() => {
    const preparedItems = prepared();
    const currentWidth = width();
    const currentHeight = height();

    if (preparedItems.length === 0) {
      // Avoid synchronous setState in effect (lint rule); schedule microtask instead.
      queueMicrotask(() => setWords([]));
      return;
    }

    let cancelled = false;
    let layout: { start: () => void; stop: () => void } | null = null;

    (async () => {
      const mod = await loadChunkWithRecovery(() => import('d3-cloud'));
      if (cancelled) return;

      const scale = createFontScale(preparedItems.map((w) => w.weight), preparedItems.length, currentWidth, currentHeight);
      const cloudFactory = mod.default as unknown as () => D3CloudLayout;
      const padding = preparedItems.length > 120 ? 0 : preparedItems.length > 70 ? 1 : 2;

      const nextLayout = cloudFactory()
        .size([currentWidth, currentHeight])
        .words(
          preparedItems.map((w) => ({
            id: w.id,
            text: w.text,
            count: w.weight,
            size: scale(w.weight),
            x: 0,
            y: 0,
            rotate: 0,
            meta: w.meta ?? w.id,
          }))
        )
        .padding(padding)
        .rotate(() => 0)
        .font('system-ui')
        .fontWeight(() => 700)
        .fontSize((d: LayoutWord) => d.size)
        .spiral('archimedean')
        .on('end', (result: LayoutWord[]) => {
          if (!cancelled) setWords(result);
        });

      layout = nextLayout;
      nextLayout.start();
    })();

    return () => {
      cancelled = true;
      layout?.stop();
    };
  });

  return (
    <div ref={(el) => { containerRef = el; }} class={cn('w-full', props.class, props.class)} aria-label={props.ariaLabel}>
      <svg
        width="100%"
        height={height()}
        viewBox={`${-width() / 2} ${-height() / 2} ${width()} ${height()}`}
        role="img"
        aria-label={props.ariaLabel}
      >
        <rect x={-width() / 2} y={-height() / 2} width={width()} height={height()} rx={12} class="fill-muted/40" />
        <g>
          <For each={words()}>
            {(w) => {
              const isHovered = () => hoveredWordId() === w.id;
              const isDimmed = () => hoveredWordId() !== null && !isHovered();
              return (
                <text
                  transform={`translate(${w.x},${w.y}) rotate(${w.rotate})`}
                  text-anchor="middle"
                  dominant-baseline="central"
                  role={props.onWordClick ? 'button' : undefined}
                  tabindex={props.onWordClick ? 0 : -1}
                  aria-label={`${w.text} (${w.count})`}
                  style={{
                    'font-family': 'system-ui',
                    'font-size': `${w.size}px`,
                    'font-weight': isHovered() ? 800 : 700,
                    fill: getColor(w.id),
                    cursor: props.onWordClick ? 'pointer' : 'default',
                    'user-select': 'none',
                    opacity: isDimmed() ? 0.4 : 1,
                    transition: 'opacity 120ms ease-out',
                  }}
                  onMouseEnter={() => setHoveredWordId(w.id)}
                  onMouseLeave={() => setHoveredWordId((prev) => (prev === w.id ? null : prev))}
                  onFocus={() => setHoveredWordId(w.id)}
                  onBlur={() => setHoveredWordId((prev) => (prev === w.id ? null : prev))}
                  onClick={() => props.onWordClick?.(w.meta)}
                  onKeyDown={(e) => {
                    if (!props.onWordClick) return;
                    if (e.key === 'Enter' || e.key === ' ') {
                      e.preventDefault();
                      props.onWordClick(w.meta);
                    }
                  }}
                >
                  <title>{`${w.text} (${w.count})`}</title>
                  {w.text}
                </text>
              );
            }}
          </For>
        </g>
      </svg>
    </div>
  );
}
