import { createMemo, For, Show } from 'solid-js';
import type { JSX } from '@solidjs/web';

type ArchiveTagGroupsProps = {
  tags: string[];
  renderTag: (tag: string) => JSX.Element;
};

export function ArchiveTagGroups(props: ArchiveTagGroupsProps) {
  const groups = createMemo(() => {
    const grouped: Record<string, string[]> = {};
    for (const tag of props.tags) {
      const idx = tag.indexOf(':');
      const ns = idx > 0 ? tag.slice(0, idx).trim().toLowerCase() : 'tags';
      if (!grouped[ns]) grouped[ns] = [];
      grouped[ns].push(tag);
    }
    return grouped;
  });

  const order = createMemo(() => Object.keys(groups()).sort((a, b) => a.localeCompare(b)));

  return (
    <Show when={order().length > 0}>
      <div class="grid gap-5">
        <For each={order()}>
          {(ns) => (
            <div>
              <h3 class="mb-2 text-xs font-medium text-foreground capitalize">
                {ns}
              </h3>
              <div class="flex flex-wrap gap-2">
                <For each={groups()[ns]}>{(tag) => props.renderTag(tag)}</For>
              </div>
            </div>
          )}
        </For>
      </div>
    </Show>
  );
}
