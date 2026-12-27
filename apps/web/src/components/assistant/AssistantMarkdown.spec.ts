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
      { type: 'heading', text: '标题' },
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

  it('keeps unmatched markers as plain text', () => {
    expect(parseInlineTokens('**未闭合 `x')).toEqual([
      { type: 'text', value: '**未闭合 `x' },
    ]);
  });
});
