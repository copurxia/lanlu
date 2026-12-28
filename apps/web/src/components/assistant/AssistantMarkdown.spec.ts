import { describe, expect, it } from 'vitest';
import { parseInlineTokens, parseMarkdownBlocks } from './AssistantMarkdown';

describe('AssistantMarkdown parser', () => {
  it('parses bold and inline code tokens', () => {
    expect(parseInlineTokens('找到 **《海风来信》**（arcid: `abc`）')).toEqual([
      { type: 'text', value: '找到 ' },
      { type: 'bold', value: '《海风来信》' },
      { type: 'text', value: '（arcid: ' },
      { type: 'code', value: 'abc' },
      { type: 'text', value: '）' },
    ]);
  });

  it('parses paragraphs, lists, continuation lines and headings', () => {
    const blocks = parseMarkdownBlocks(
      '找到 1 个：\n\n- **A**\n  说明\n- B\n\n1. 第一\n2. 第二\n\n### 标题'
    );
    expect(blocks).toEqual([
      { type: 'paragraph', text: '找到 1 个：' },
      { type: 'unordered-list', items: ['**A**\n说明', 'B'] },
      { type: 'ordered-list', items: ['第一', '第二'] },
      { type: 'heading', text: '标题', level: 3 },
    ]);
  });

  it('parses markdown tables and skips separator rows', () => {
    const blocks = parseMarkdownBlocks(
      '| 分类 | 归档数 |\n| --- | ---: |\n| 科幻 | 1 |\n| 治愈 | 2 |'
    );
    expect(blocks).toEqual([
      { type: 'table', headers: ['分类', '归档数'], rows: [['科幻', '1'], ['治愈', '2']] },
    ]);
  });

  it('parses fenced code blocks with language and preserves content', () => {
    const blocks = parseMarkdownBlocks('说明：\n\n```ts\nconst a = 1;\n  console.log(a);\n```\n结尾');
    expect(blocks).toEqual([
      { type: 'paragraph', text: '说明：' },
      { type: 'code', language: 'ts', text: 'const a = 1;\n  console.log(a);' },
      { type: 'paragraph', text: '结尾' },
    ]);
    expect(parseMarkdownBlocks('```\nunclosed')).toEqual([
      { type: 'code', language: '', text: 'unclosed' },
    ]);
  });

  it('parses blockquotes and horizontal rules', () => {
    const blocks = parseMarkdownBlocks('> 引用第一行\n> 引用第二行\n\n---\n\n正文');
    expect(blocks).toEqual([
      { type: 'blockquote', text: '引用第一行\n引用第二行' },
      { type: 'hr' },
      { type: 'paragraph', text: '正文' },
    ]);
  });

  it('parses italic, strikethrough, links, images and autolinks', () => {
    expect(
      parseInlineTokens('*斜体* ~~删除~~ [链接](https://example.com) ![图](/api/assets/1) https://example.org/a?b=1。')
    ).toEqual([
      { type: 'italic', value: '斜体' },
      { type: 'text', value: ' ' },
      { type: 'strike', value: '删除' },
      { type: 'text', value: ' ' },
      { type: 'link', value: '链接', href: 'https://example.com' },
      { type: 'text', value: ' ' },
      { type: 'image', value: '图', src: '/api/assets/1' },
      { type: 'text', value: ' ' },
      { type: 'link', value: 'https://example.org/a?b=1', href: 'https://example.org/a?b=1' },
      { type: 'text', value: '。' },
    ]);
  });

  it('rejects unsafe link and image protocols', () => {
    expect(parseInlineTokens('[x](javascript:alert(1)) ![x](javascript:alert(1))')).toEqual([
      { type: 'text', value: '[x](javascript:alert(1)) ![x](javascript:alert(1))' },
    ]);
    expect(parseInlineTokens('[x](data:text/html,boom)')).toEqual([
      { type: 'text', value: '[x](data:text/html,boom)' },
    ]);
    expect(parseInlineTokens('![x](data:image/png;base64,AAAA)')).toEqual([
      { type: 'text', value: '![x](data:image/png;base64,AAAA)' },
    ]);
  });

  it('supports escaped markers as plain text', () => {
    expect(parseInlineTokens('\\*not italic\\* and \\\\')).toEqual([
      { type: 'text', value: '*not italic* and \\' },
    ]);
  });

  it('keeps unmatched markers as plain text', () => {
    expect(parseInlineTokens('**未闭合 `x')).toEqual([
      { type: 'text', value: '**未闭合 `x' },
    ]);
  });
});
