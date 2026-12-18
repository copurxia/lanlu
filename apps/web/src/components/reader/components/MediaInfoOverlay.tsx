import { createMemo, For, Show } from 'solid-js';

type KV = { key: string; value: string };

function splitTokens(line: string) {
  return line
    .trim()
    .split(/\s{2,}/g)
    .map((s) => s.trim())
    .filter(Boolean);
}

function pairTokens(tokens: string[]): KV[] {
  const pairs: KV[] = [];
  for (let i = 0; i < tokens.length; i += 2) {
    const key = tokens[i];
    const value = tokens[i + 1];
    if (!key || !value) continue;
    pairs.push({ key, value });
  }
  return pairs;
}

function StatusBadge(props: { value: string }) {
  const v = () => props.value.toLowerCase();
  const isOn = () => v() === 'on' || v() === 'true' || v() === 'enabled';
  const isOff = () => v() === 'off' || v() === 'false' || v() === 'disabled';
  const color = () =>
    isOn()
      ? 'bg-emerald-500/15 border-emerald-500/25 text-emerald-700 dark:text-emerald-200'
      : isOff()
        ? 'bg-muted/40 border-border/50 text-muted-foreground'
        : 'bg-sky-500/15 border-sky-500/25 text-sky-700 dark:text-sky-200';
  return (
    <span class={`inline-flex items-center rounded-md border px-1.5 py-0.5 text-[10px] ${color()}`}>
      {props.value}
    </span>
  );
}

function Pill(props: {
  children?: any;
  tone?: 'neutral' | 'strong';
}) {
  const cls = () =>
    props.tone === 'strong'
      ? 'border-border/70 bg-background/60 text-foreground'
      : 'border-border/60 bg-muted/30 text-muted-foreground';
  return (
    <span class={`inline-flex items-center rounded-md border px-1.5 py-0.5 text-[10px] font-mono ${cls()}`}>
      {props.children}
    </span>
  );
}

function KVGrid(props: { items: KV[] }) {
  return (
    <div class="grid grid-cols-[auto_1fr] gap-x-2 gap-y-1 text-[11px] leading-snug">
      <For each={props.items}>
        {(kv, idx) => (
          <div class="contents">
            <div class="text-muted-foreground">{kv.key}</div>
            <div class="text-foreground break-all">{kv.value}</div>
          </div>
        )}
      </For>
    </div>
  );
}

function CompactKVRow(props: { items: KV[] }) {
  return (
    <div class="flex flex-wrap gap-1.5">
      <For each={props.items}>
        {(kv) => (
          <div class="inline-flex items-center gap-1 rounded-md border border-border/60 bg-muted/30 px-1.5 py-0.5 text-[10px]">
            <span class="text-muted-foreground">{kv.key}</span>
            <span class="text-foreground font-mono">{kv.value}</span>
          </div>
        )}
      </For>
    </div>
  );
}

type MediaBlock = {
  prefix: string;
  title: { type: string; name: string; flags: string[] } | null;
  rows: KV[][];
  rawLines: string[];
};

function parseMediaBlocks(lines: string[]) {
  const blocks: MediaBlock[] = [];
  const byPrefix = new Map<string, MediaBlock>();

  const getBlock = (prefix: string) => {
    const existing = byPrefix.get(prefix);
    if (existing) return existing;
    const created: MediaBlock = { prefix, title: null, rows: [], rawLines: [] };
    byPrefix.set(prefix, created);
    blocks.push(created);
    return created;
  };

  for (const line of lines) {
    const match = line.match(/^(#\d+)\s+(.*)$/);
    const prefix = match?.[1] ? match[1] : '';
    const content = match?.[2] ? match[2] : line;
    const block = getBlock(prefix);
    block.rawLines.push(content);

    const tokens = splitTokens(content);
    if (!tokens.length) continue;

    if (!block.title) {
      const type = tokens[0];
      const name = tokens[1] || '';
      if (type === 'image' || type === 'video' || type === 'audio' || type === 'html') {
        block.title = { type, name, flags: tokens.slice(2) };
        continue;
      }
    }

    block.rows.push(pairTokens(tokens));
  }

  return blocks;
}

export function MediaInfoOverlay(props: {
  lines: string[];
  sidebarOpen: boolean;
  t: (key: string) => string;
}) {
  const data = createMemo(() => {
    const lines = props.lines;
    if (!lines.length) return null;

    const header = lines[0] || '';
    const uiLine = lines.find((l) => l.startsWith('ui ')) || '';
    const cfgLines = lines.filter((l) => l.startsWith('cfg '));
    const envLine = lines.find((l) => l.startsWith('env ')) || '';
    const loadLine = lines.find((l) => l.startsWith('load ')) || '';

    const consumed = new Set<string>([header, uiLine, envLine, loadLine, ...cfgLines].filter(Boolean));
    const mediaLines = lines.filter((l) => !consumed.has(l));

    const uiItems = uiLine ? pairTokens(splitTokens(uiLine.replace(/^ui\s+/, ''))) : [];
    const cfgItems = cfgLines.flatMap((l) => pairTokens(splitTokens(l.replace(/^cfg\s+/, ''))));
    const envItems = envLine ? pairTokens(splitTokens(envLine.replace(/^env\s+/, ''))) : [];
    const loadItems = loadLine ? pairTokens(splitTokens(loadLine.replace(/^load\s+/, ''))) : [];

    const blocks = parseMediaBlocks(mediaLines);
    return { header, uiItems, cfgItems, envItems, loadItems, blocks };
  });

  return (
    <Show when={data()}>
      {(d) => (
        <div
          class={[
            'absolute top-3 z-30 pointer-events-none select-none',
            props.sidebarOpen ? 'left-3 md:left-[calc(280px+12px)] lg:left-[calc(320px+12px)]' : 'left-3',
          ].join(' ')}
        >
          <div class="w-[min(92vw,560px)] lg:w-[520px] overflow-hidden rounded-xl border border-border/60 bg-background/85 shadow-xl backdrop-blur-md">
            <div class="flex items-center justify-between gap-2 border-b border-border/60 px-3 py-2">
              <div class="text-[12px] font-medium text-foreground font-mono">{d().header}</div>
              <div class="text-[10px] text-muted-foreground">{props.t('reader.mediaInfo')}</div>
            </div>

            <div class="space-y-2 px-3 py-2">
              {(d().uiItems.length > 0 || d().cfgItems.length > 0) && (
                <div class="space-y-1.5">
                  {d().uiItems.length > 0 && (
                    <div class="flex flex-wrap gap-1.5">
                      <For each={d().uiItems}>
                        {(kv) => (
                          <div class="inline-flex items-center gap-1 rounded-md border border-border/60 bg-muted/30 px-1.5 py-0.5 text-[10px]">
                            <span class="text-muted-foreground">{kv.key}</span>
                            <StatusBadge value={kv.value} />
                          </div>
                        )}
                      </For>
                    </div>
                  )}
                  {d().cfgItems.length > 0 && (
                    <div class="flex flex-wrap gap-1.5">
                      <For each={d().cfgItems}>
                        {(kv) => (
                          <div class="inline-flex items-center gap-1 rounded-md border border-border/60 bg-muted/30 px-1.5 py-0.5 text-[10px]">
                            <span class="text-muted-foreground">{kv.key}</span>
                            <StatusBadge value={kv.value} />
                          </div>
                        )}
                      </For>
                    </div>
                  )}
                </div>
              )}

              {(d().envItems.length > 0 || d().loadItems.length > 0) && (
                <div class="grid grid-cols-1 gap-2 sm:grid-cols-2">
                  {d().envItems.length > 0 ? (
                    <div class="rounded-lg border border-border/60 bg-muted/30 p-2">
                      <div class="mb-1 text-[10px] uppercase tracking-wide text-muted-foreground">{props.t('reader.mediaInfoEnv')}</div>
                      <CompactKVRow items={d().envItems} />
                    </div>
                  ) : null}
                  {d().loadItems.length > 0 ? (
                    <div class="rounded-lg border border-border/60 bg-muted/30 p-2">
                      <div class="mb-1 text-[10px] uppercase tracking-wide text-muted-foreground">{props.t('reader.mediaInfoLoad')}</div>
                      <CompactKVRow items={d().loadItems} />
                    </div>
                  ) : null}
                </div>
              )}

              {d().blocks.length > 0 && (
                <div class="space-y-2">
                  <For each={d().blocks}>
                    {(block, blockIdx) => {
                      const title = () => block.title;
                      const type = () => title()?.type || 'media';
                      const name = () => title()?.name || '';
                      const flags = () => title()?.flags || [];

                      return (
                        <div class="rounded-lg border border-border/60 bg-muted/20 p-2">
                          <div class="flex items-center justify-between gap-2">
                            <div class="flex items-center gap-2 min-w-0">
                              <Pill tone="strong">{block.prefix ? block.prefix : 'P'}</Pill>
                              <Pill tone="strong">{type()}</Pill>
                              <div class="truncate text-[11px] text-foreground font-mono">{name()}</div>
                            </div>
                            {flags().length > 0 ? (
                              <div class="flex gap-1">
                                <For each={flags().slice(0, 3)}>
                                  {(f) => (
                                    <span class="inline-flex items-center rounded-md border border-border/60 bg-muted/30 px-1.5 py-0.5 text-[10px] text-muted-foreground">
                                      {f}
                                    </span>
                                  )}
                                </For>
                                {flags().length > 3 ? (
                                  <span class="text-[10px] text-muted-foreground">+{flags().length - 3}</span>
                                ) : null}
                              </div>
                            ) : null}
                          </div>

                          <div class="mt-2 space-y-2">
                            <For each={block.rows}>
                              {(row) => (
                                <div class="rounded-md border border-border/60 bg-background/40 p-2">
                                  <KVGrid items={row} />
                                </div>
                              )}
                            </For>
                          </div>
                        </div>
                      );
                    }}
                  </For>
                </div>
              )}
            </div>
          </div>
        </div>
      )}
    </Show>
  );
}
