import { For, createSignal, createTrackedEffect, onSettled } from 'solid-js';

export type InlineToken =
  | { type: 'text'; value: string }
  | { type: 'bold'; value: string }
  | { type: 'italic'; value: string }
  | { type: 'strike'; value: string }
  | { type: 'code'; value: string }
  | { type: 'link'; value: string; href: string }
  | { type: 'image'; value: string; src: string };

export type MarkdownBlock =
  | { type: 'paragraph'; text: string }
  | { type: 'heading'; text: string; level: number }
  | { type: 'unordered-list'; items: string[] }
  | { type: 'ordered-list'; items: string[] }
  | { type: 'table'; headers: string[]; rows: string[][] }
  | { type: 'code'; language: string; text: string }
  | { type: 'blockquote'; text: string }
  | { type: 'hr' };

const STREAM_MARKDOWN_RENDER_INTERVAL = 96;

function parseTableRow(line: string): string[] {
  let inner = line.trim();
  if (inner.startsWith('|')) inner = inner.slice(1);
  if (inner.endsWith('|')) inner = inner.slice(0, -1);
  return inner.split('|').map((cell) => cell.trim());
}

function isTableSeparator(cells: string[]): boolean {
  return cells.length > 0 && cells.every((cell) => /^:?-{1,}:?$/.test(cell));
}

function sanitizeHref(raw: string): string | null {
  const url = raw.trim();
  if (!url) return null;
  if (/^(https?:\/\/|mailto:)/i.test(url)) return url;
  if (url.startsWith('/') || url.startsWith('./') || url.startsWith('../') || url.startsWith('#')) {
    return url;
  }
  return null;
}

function sanitizeImageSrc(raw: string): string | null {
  const url = raw.trim();
  if (!url) return null;
  if (/^https?:\/\//i.test(url)) return url;
  if (url.startsWith('/') || url.startsWith('./') || url.startsWith('../')) return url;
  return null;
}

function parseDestination(raw: string): { url: string; } | null {
  const trimmed = raw.trim();
  if (!trimmed) return null;
  if (trimmed.startsWith('<')) {
    const end = trimmed.indexOf('>');
    if (end <= 1) return null;
    return { url: trimmed.slice(1, end) };
  }
  const match = trimmed.match(/^(\S+)(?:\s+["'][^"']*["'])?$/);
  if (!match) return null;
  return { url: match[1] };
}

function trimUrlTail(raw: string): string {
  return raw.replace(/[.,;:!?，。；：！？]+$/, '');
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

  const findClosing = (marker: string, from: number): number => {
    const end = text.indexOf(marker, from);
    return end > from ? end : -1;
  };

  while (i < text.length) {
    // Backslash escape: keep the escaped character as plain text.
    if (text[i] === '\\' && i + 1 < text.length) {
      buffer += text[i + 1];
      i += 2;
      continue;
    }

    // Image: ![alt](url)
    if (text.startsWith('![', i)) {
      const closeBracket = text.indexOf(']', i + 2);
      if (closeBracket > i + 2 && text[closeBracket + 1] === '(') {
        const closeParen = text.indexOf(')', closeBracket + 2);
        if (closeParen > closeBracket + 2) {
          const dest = parseDestination(text.slice(closeBracket + 2, closeParen));
          const src = dest ? sanitizeImageSrc(dest.url) : null;
          if (dest && src) {
            flush();
            tokens.push({ type: 'image', value: text.slice(i + 2, closeBracket), src });
            i = closeParen + 1;
            continue;
          }
        }
      }
    }

    // Link: [text](url)
    if (text[i] === '[') {
      const closeBracket = text.indexOf(']', i + 1);
      if (closeBracket > i + 1 && text[closeBracket + 1] === '(') {
        const closeParen = text.indexOf(')', closeBracket + 2);
        if (closeParen > closeBracket + 2) {
          const dest = parseDestination(text.slice(closeBracket + 2, closeParen));
          const href = dest ? sanitizeHref(dest.url) : null;
          if (dest && href) {
            flush();
            tokens.push({ type: 'link', value: text.slice(i + 1, closeBracket), href });
            i = closeParen + 1;
            continue;
          }
        }
      }
    }

    // Inline code: `code`
    if (text[i] === '`') {
      const end = text.indexOf('`', i + 1);
      if (end > i + 1) {
        flush();
        tokens.push({ type: 'code', value: text.slice(i + 1, end) });
        i = end + 1;
        continue;
      }
    }

    // Bold: **text** or __text__
    if (text.startsWith('**', i) || text.startsWith('__', i)) {
      const marker = text.slice(i, i + 2);
      const end = findClosing(marker, i + 2);
      if (end > i + 2) {
        flush();
        tokens.push({ type: 'bold', value: text.slice(i + 2, end) });
        i = end + 2;
        continue;
      }
    }

    // Strikethrough: ~~text~~
    if (text.startsWith('~~', i)) {
      const end = findClosing('~~', i + 2);
      if (end > i + 2) {
        flush();
        tokens.push({ type: 'strike', value: text.slice(i + 2, end) });
        i = end + 2;
        continue;
      }
    }

    // Italic: *text* or _text_
    if ((text[i] === '*' || text[i] === '_') && text[i + 1] !== text[i]) {
      const marker = text[i];
      const end = text.indexOf(marker, i + 1);
      if (end > i + 1) {
        flush();
        tokens.push({ type: 'italic', value: text.slice(i + 1, end) });
        i = end + 1;
        continue;
      }
    }

    // Bare URL autolink
    if (text.startsWith('http://', i) || text.startsWith('https://', i)) {
      const match = text.slice(i).match(/^https?:\/\/[^\s<>"']+/i);
      if (match) {
        const url = trimUrlTail(match[0]);
        if (url.length > 8 && sanitizeHref(url)) {
          flush();
          tokens.push({ type: 'link', value: url, href: url });
          i += url.length;
          continue;
        }
      }
    }

    buffer += text[i];
    i += 1;
  }
  flush();
  return tokens;
}

function isHorizontalRule(line: string): boolean {
  return /^(?:-\s*){3,}$/.test(line) || /^(?:\*\s*){3,}$/.test(line) || /^(?:_\s*){3,}$/.test(line);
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

    // Fenced code block
    const fenceMatch = line.match(/^(`{3,}|~{3,})(.*)$/);
    if (fenceMatch) {
      flushParagraph();
      flushList();
      const fence = fenceMatch[1];
      const language = fenceMatch[2].trim();
      const codeLines: string[] = [];
      idx += 1;
      while (idx < lines.length) {
        const candidate = lines[idx].trim();
        if (candidate.startsWith(fence[0].repeat(fence.length))) {
          break;
        }
        codeLines.push(lines[idx]);
        idx += 1;
      }
      blocks.push({ type: 'code', language, text: codeLines.join('\n') });
      continue;
    }

    if (isHorizontalRule(line)) {
      flushParagraph();
      flushList();
      blocks.push({ type: 'hr' });
      continue;
    }

    if (line.startsWith('>')) {
      flushParagraph();
      flushList();
      const quoteLines: string[] = [];
      while (idx < lines.length && lines[idx].trim().startsWith('>')) {
        quoteLines.push(lines[idx].trim().replace(/^>\s?/, ''));
        idx += 1;
      }
      idx -= 1;
      blocks.push({ type: 'blockquote', text: quoteLines.join('\n') });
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

    const heading = line.match(/^(#{1,6})\s+(.*?)\s*#*\s*$/);
    if (heading) {
      flushParagraph();
      flushList();
      blocks.push({ type: 'heading', text: heading[2], level: heading[1].length });
      continue;
    }

    const unordered = line.match(/^[-*+]\s+(.*)$/);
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
        if (token.type === 'italic') {
          return <em>{token.value}</em>;
        }
        if (token.type === 'strike') {
          return <del class="line-through">{token.value}</del>;
        }
        if (token.type === 'code') {
          return (
            <code class="break-all rounded bg-muted px-1 py-0.5 font-mono text-[0.85em]">
              {token.value}
            </code>
          );
        }
        if (token.type === 'link') {
          return (
            <a
              href={token.href}
              target="_blank"
              rel="noopener noreferrer"
              class="break-all text-primary underline underline-offset-2"
            >
              {token.value}
            </a>
          );
        }
        if (token.type === 'image') {
          return (
            <a href={token.src} target="_blank" rel="noopener noreferrer" class="inline-block max-w-full">
              <img
                src={token.src}
                alt={token.value}
                loading="lazy"
                decoding="async"
                class="max-h-64 max-w-full rounded-lg border border-border/60 object-contain"
              />
            </a>
          );
        }
        return <>{token.value}</>;
      }}
    </For>
  );
}

function headingClass(level: number): string {
  if (level <= 1) return 'text-base font-semibold';
  if (level === 2) return 'text-[15px] font-semibold';
  return 'text-sm font-semibold';
}

export function AssistantMarkdown(props: { content: string; streaming?: boolean }) {
  const [renderedContent, setRenderedContent] = createSignal('');
  let pendingContent = '';
  let timer: ReturnType<typeof setTimeout> | null = null;
  let lastRenderedAt = 0;
  let hasRendered = false;

  const clearTimer = () => {
    if (timer !== null) {
      clearTimeout(timer);
      timer = null;
    }
  };

  const renderNow = () => {
    clearTimer();
    setRenderedContent(props.content);
    lastRenderedAt = performance.now();
    hasRendered = true;
  };

  createTrackedEffect(() => {
    const content = props.content;
    pendingContent = content;
    const streaming = props.streaming === true;
    if (!streaming) {
      renderNow();
      return;
    }
    const elapsed = performance.now() - lastRenderedAt;
    if (!hasRendered || elapsed >= STREAM_MARKDOWN_RENDER_INTERVAL) {
      renderNow();
      return;
    }
    if (timer !== null) return;
    timer = setTimeout(() => {
      timer = null;
      setRenderedContent(pendingContent);
      lastRenderedAt = performance.now();
      hasRendered = true;
    }, STREAM_MARKDOWN_RENDER_INTERVAL - elapsed);
  });

  onSettled(() => () => clearTimer());

  return (
    <div class="space-y-2 whitespace-pre-wrap break-words text-sm leading-6 text-foreground">
      <For each={parseMarkdownBlocks(renderedContent())}>
        {(block) => {
          if (block.type === 'heading') {
            return (
              <div class={headingClass(block.level)}>
                <InlineText text={block.text} />
              </div>
            );
          }
          if (block.type === 'code') {
            return (
              <div class="overflow-hidden rounded-lg border border-border bg-muted/40">
                {block.language ? (
                  <div class="border-b border-border/60 px-3 py-1.5 font-mono text-[10px] uppercase tracking-wide text-muted-foreground">
                    {block.language}
                  </div>
                ) : null}
                <pre class="overflow-x-auto p-3 text-xs leading-5">
                  <code class="whitespace-pre font-mono">{block.text}</code>
                </pre>
              </div>
            );
          }
          if (block.type === 'blockquote') {
            return (
              <blockquote class="border-l-2 border-border pl-3 text-muted-foreground">
                <InlineText text={block.text} />
              </blockquote>
            );
          }
          if (block.type === 'hr') {
            return <hr class="border-border/70" />;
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
