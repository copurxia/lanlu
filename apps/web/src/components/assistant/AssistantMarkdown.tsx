import { For } from 'solid-js';

type InlineToken = { type: 'text' | 'bold' | 'code'; value: string };

export type MarkdownBlock =
  | { type: 'paragraph'; text: string }
  | { type: 'heading'; text: string }
  | { type: 'unordered-list'; items: string[] }
  | { type: 'ordered-list'; items: string[] }
  | { type: 'table'; headers: string[]; rows: string[][] };

function parseTableRow(line: string): string[] {
  let inner = line.trim();
  if (inner.startsWith('|')) inner = inner.slice(1);
  if (inner.endsWith('|')) inner = inner.slice(0, -1);
  return inner.split('|').map((cell) => cell.trim());
}

function isTableSeparator(cells: string[]): boolean {
  return cells.length > 0 && cells.every((cell) => /^:?-{1,}:?$/.test(cell));
}

export function parseInlineTokens(text: string): InlineToken[] {
  const tokens: InlineToken[] = [];
  let buffer = '';
  let i = 0;

  const flush = () => {
    if (buffer) {
      tokens.push({ type: 'text', value: buffer });
      buffer = '';
    }
  };

  while (i < text.length) {
    if (text.startsWith('**', i)) {
      const end = text.indexOf('**', i + 2);
      if (end > i + 2) {
        flush();
        tokens.push({ type: 'bold', value: text.slice(i + 2, end) });
        i = end + 2;
        continue;
      }
    }
    if (text[i] === '`') {
      const end = text.indexOf('`', i + 1);
      if (end > i + 1) {
        flush();
        tokens.push({ type: 'code', value: text.slice(i + 1, end) });
        i = end + 1;
        continue;
      }
    }
    buffer += text[i];
    i += 1;
  }
  flush();
  return tokens;
}

export function parseMarkdownBlocks(text: string): MarkdownBlock[] {
  const lines = text.replace(/\r\n/g, '\n').split('\n');
  const blocks: MarkdownBlock[] = [];
  let paragraph: string[] = [];
  let listType: 'unordered-list' | 'ordered-list' | null = null;
  let listItems: string[] = [];

  const flushParagraph = () => {
    if (paragraph.length > 0) {
      blocks.push({ type: 'paragraph', text: paragraph.join('\n') });
      paragraph = [];
    }
  };
  const flushList = () => {
    if (listType && listItems.length > 0) {
      blocks.push({ type: listType, items: listItems });
    }
    listType = null;
    listItems = [];
  };

  for (let idx = 0; idx < lines.length; idx += 1) {
    const rawLine = lines[idx];
    const line = rawLine.trim();
    if (!line) {
      flushParagraph();
      flushList();
      continue;
    }
    if (listType && listItems.length > 0 && /^\s+/.test(rawLine)) {
      listItems[listItems.length - 1] = `${listItems[listItems.length - 1]}\n${line}`;
      continue;
    }
    if (line.startsWith('|') && line.includes('|')) {
      flushParagraph();
      flushList();
      const tableLines: string[] = [];
      while (idx < lines.length && lines[idx].trim().startsWith('|')) {
        tableLines.push(lines[idx].trim());
        idx += 1;
      }
      idx -= 1;
      const parsedRows = tableLines
        .map(parseTableRow)
        .filter((cells) => cells.length > 0 && !isTableSeparator(cells));
      if (parsedRows.length > 0) {
        blocks.push({ type: 'table', headers: parsedRows[0], rows: parsedRows.slice(1) });
      }
      continue;
    }
    const heading = line.match(/^#{1,6}\s+(.*)$/);
    if (heading) {
      flushParagraph();
      flushList();
      blocks.push({ type: 'heading', text: heading[1] });
      continue;
    }
    const unordered = line.match(/^[-*]\s+(.*)$/);
    if (unordered) {
      flushParagraph();
      if (listType !== 'unordered-list') {
        flushList();
        listType = 'unordered-list';
      }
      listItems.push(unordered[1]);
      continue;
    }
    const ordered = line.match(/^\d+[.)]\s+(.*)$/);
    if (ordered) {
      flushParagraph();
      if (listType !== 'ordered-list') {
        flushList();
        listType = 'ordered-list';
      }
      listItems.push(ordered[1]);
      continue;
    }
    flushList();
    paragraph.push(line);
  }
  flushParagraph();
  flushList();
  return blocks;
}

function InlineText(props: { text: string }) {
  return (
    <For each={parseInlineTokens(props.text)}>
      {(token) => {
        if (token.type === 'bold') {
          return <strong class="font-semibold">{token.value}</strong>;
        }
        if (token.type === 'code') {
          return (
            <code class="break-all rounded bg-muted px-1 py-0.5 font-mono text-[0.85em]">
              {token.value}
            </code>
          );
        }
        return <>{token.value}</>;
      }}
    </For>
  );
}

export function AssistantMarkdown(props: { content: string }) {
  return (
    <div class="space-y-2 whitespace-pre-wrap break-words text-sm leading-6 text-foreground">
      <For each={parseMarkdownBlocks(props.content)}>
        {(block) => {
          if (block.type === 'heading') {
            return (
              <div class="font-semibold text-foreground">
                <InlineText text={block.text} />
              </div>
            );
          }
          if (block.type === 'unordered-list') {
            return (
              <ul class="list-disc space-y-1 pl-5">
                <For each={block.items}>
                  {(item) => (
                    <li>
                      <InlineText text={item} />
                    </li>
                  )}
                </For>
              </ul>
            );
          }
          if (block.type === 'table') {
            return (
              <div class="overflow-x-auto">
                <table class="w-full border-collapse text-left text-xs">
                  <thead>
                    <tr class="border-b border-border">
                      <For each={block.headers}>
                        {(header) => (
                          <th class="px-2 py-1.5 font-medium text-muted-foreground">
                            <InlineText text={header} />
                          </th>
                        )}
                      </For>
                    </tr>
                  </thead>
                  <tbody>
                    <For each={block.rows}>
                      {(row) => (
                        <tr class="border-b border-border/50 last:border-0">
                          <For each={row}>
                            {(cell) => (
                              <td class="px-2 py-1.5 align-top">
                                <InlineText text={cell} />
                              </td>
                            )}
                          </For>
                        </tr>
                      )}
                    </For>
                  </tbody>
                </table>
              </div>
            );
          }
          if (block.type === 'ordered-list') {
            return (
              <ol class="list-decimal space-y-1 pl-5">
                <For each={block.items}>
                  {(item) => (
                    <li>
                      <InlineText text={item} />
                    </li>
                  )}
                </For>
              </ol>
            );
          }
          return (
            <p>
              <InlineText text={block.text} />
            </p>
          );
        }}
      </For>
    </div>
  );
}
