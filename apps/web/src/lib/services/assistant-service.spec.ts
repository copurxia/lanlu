import { describe, expect, it } from 'vitest';
import { extractSseEvents, parseSseBlock } from './assistant-service';

describe('assistant-service SSE parsing', () => {
  it('parses step events', () => {
    expect(
      parseSseBlock(
        'event: step\ndata: {"stage":"tool_start","round":2,"tool":"lanlu_search","arguments":"query=sea","ok":true,"resultPreview":""}'
      )
    ).toEqual({
      type: 'step',
      step: {
        stage: 'tool_start',
        round: 2,
        tool: 'lanlu_search',
        arguments: 'query=sea',
        ok: true,
        resultPreview: '',
        attachments: [],
      },
    });
    expect(parseSseBlock('event: step\ndata: {"stage":"tool_end","ok":false}')).toEqual({
      type: 'step',
      step: {
        stage: 'tool_end',
        round: 0,
        tool: '',
        arguments: '',
        ok: false,
        resultPreview: '',
        attachments: [],
      },
    });
  });

  it('parses attachment cards from done and step events', () => {
    const done = parseSseBlock(
      'event: done\ndata: {"toolCalls":["lanlu_search"],"attachments":[{"kind":"archive","id":"a1","title":"海风来信","summary":"s","tags":"t1,t2","coverAssetId":7,"pagecount":12},{"kind":"","id":"skip"}]}'
    );
    expect(done).toEqual({
      type: 'done',
      toolCalls: ['lanlu_search'],
      choices: [],
      attachments: [
        {
          kind: 'archive',
          id: 'a1',
          title: '海风来信',
          summary: 's',
          tags: 't1,t2',
          coverAssetId: 7,
          pagecount: 12,
          url: '',
          name: '',
          mimeType: '',
          size: 0,
        },
      ],
    });

    const step = parseSseBlock(
      'event: step\ndata: {"stage":"tool_end","round":1,"tool":"lanlu_search","ok":true,"attachments":[{"kind":"archive","id":"a2","title":"B","coverAssetId":"9","pagecount":"3"}]}'
    );
    expect(step).toEqual({
      type: 'step',
      step: {
        stage: 'tool_end',
        round: 1,
        tool: 'lanlu_search',
        arguments: '',
        ok: true,
        resultPreview: '',
        attachments: [
          {
            kind: 'archive',
            id: 'a2',
            title: 'B',
            summary: '',
            tags: '',
            coverAssetId: 9,
            pagecount: 3,
            url: '',
            name: '',
            mimeType: '',
            size: 0,
          },
        ],
      },
    });
  });

  it('parses choice events and done choices', () => {
    const choiceBlock = parseSseBlock(
      'event: choice\ndata: {"id":"choice-1","title":"选哪个分类？","options":[{"label":"全部","description":"不限分类"},{"label":"最新","description":""},{"label":""}]}'
    );
    expect(choiceBlock).toEqual({
      type: 'choice',
      choice: {
        id: 'choice-1',
        title: '选哪个分类？',
        options: [
          { label: '全部', description: '不限分类' },
          { label: '最新', description: '' },
        ],
      },
    });
    expect(parseSseBlock('event: choice\ndata: {"id":"","title":"x","options":[]}')).toBeNull();
    const done = parseSseBlock(
      'event: done\ndata: {"toolCalls":["lanlu_ask_user"],"choices":[{"id":"c1","title":"继续吗","options":[{"label":"是"}]},{"id":"","title":"skip","options":[]}]}'
    );
    expect(done).toEqual({
      type: 'done',
      toolCalls: ['lanlu_ask_user'],
      attachments: [],
      choices: [
        { id: 'c1', title: '继续吗', options: [{ label: '是', description: '' }] },
      ],
    });
  });

  it('parses media attachments with url, name, mimeType and size', () => {
    const done = parseSseBlock(
      'event: done\ndata: {"toolCalls":[],"attachments":[{"kind":"image","id":"u1-img","url":"/api/assistant/attachments/u1-img","name":"chart.png","mimeType":"image/png","size":"2048","title":"chart"}]}'
    );
    expect(done).toEqual({
      type: 'done',
      toolCalls: [],
      choices: [],
      attachments: [
        {
          kind: 'image',
          id: 'u1-img',
          title: 'chart',
          summary: '',
          tags: '',
          coverAssetId: 0,
          pagecount: 0,
          url: '/api/assistant/attachments/u1-img',
          name: 'chart.png',
          mimeType: 'image/png',
          size: 2048,
        },
      ],
    });
  });

  it('parses status, delta, done and error events', () => {
    expect(parseSseBlock('event: status\ndata: {"stage":"thinking"}')).toEqual({
      type: 'status',
      stage: 'thinking',
    });
    expect(parseSseBlock('event: delta\ndata: {"content":"你好"}')).toEqual({
      type: 'delta',
      content: '你好',
    });
    expect(parseSseBlock('event: done\ndata: {"toolCalls":["lanlu_search"]}')).toEqual({
      type: 'done',
      toolCalls: ['lanlu_search'],
      attachments: [],
      choices: [],
    });
    expect(parseSseBlock('event: error\ndata: {"message":"boom"}')).toEqual({
      type: 'error',
      message: 'boom',
    });
  });

  it('supports CRLF, comments, multiline data and fallbacks', () => {
    const block = [
      ': keep-alive',
      'event: delta',
      'data: plain text',
    ].join('\r\n');
    expect(parseSseBlock(block)).toEqual({ type: 'delta', content: 'plain text' });

    expect(parseSseBlock('data: {"content":"no event name"}')).toBeNull();
    expect(parseSseBlock('event: done\ndata: {"toolCalls":[1,"a","",null]}')).toEqual({
      type: 'done',
      toolCalls: ['a'],
      attachments: [],
      choices: [],
    });
    expect(parseSseBlock('event: error\ndata: not-json')).toEqual({
      type: 'error',
      message: 'not-json',
    });
    expect(parseSseBlock('event: delta')).toBeNull();
  });

  it('keeps incomplete trailing text until more chunks arrive', () => {
    const first = extractSseEvents('event: delta\ndata: {"content":"a"}');
    expect(first.events).toEqual([]);
    expect(first.rest).toBe('event: delta\ndata: {"content":"a"}');

    const second = extractSseEvents(
      first.rest + '\n\nevent: done\ndata: {"toolCalls":[]}\n\n'
    );
    expect(second.events).toEqual([
      { type: 'delta', content: 'a' },
      { type: 'done', toolCalls: [], attachments: [], choices: [] },
    ]);
    expect(second.rest).toBe('');
  });

  it('parses the final block when flushing without a trailing blank line', () => {
    const result = extractSseEvents('event: delta\ndata: {"content":"tail"}', true);
    expect(result.events).toEqual([{ type: 'delta', content: 'tail' }]);
    expect(result.rest).toBe('');
  });

  it('ignores unknown events and empty blocks', () => {
    const result = extractSseEvents(
      'event: ping\ndata: {}\n\n\nevent: delta\ndata: {"content":"ok"}\n\n',
      false
    );
    expect(result.events).toEqual([{ type: 'delta', content: 'ok' }]);
  });

  it('parses session and reset events with conversation aliases', () => {
    expect(parseSseBlock('event: session\ndata: {"sessionId":"conv-1"}')).toEqual({
      type: 'session',
      sessionId: 'conv-1',
    });
    expect(parseSseBlock('event: session\ndata: {"conversationId":"conv-2"}')).toEqual({
      type: 'session',
      sessionId: 'conv-2',
    });
    expect(parseSseBlock('event: session\ndata: {"sessionId":""}')).toBeNull();
    expect(parseSseBlock('event: reset\ndata: {}')).toEqual({ type: 'reset' });
  });

  it('extracts a streaming session with reset and incremental deltas in order', () => {
    const stream = [
      'event: session\ndata: {"sessionId":"conv-9"}',
      '',
      'event: step\ndata: {"stage":"tool_start","round":1,"tool":"lanlu_ask_user"}',
      '',
      'event: delta\ndata: {"content":"先看看"}',
      '',
      'event: reset\ndata: {}',
      '',
      'event: delta\ndata: {"content":"最终回答"}',
      '',
      'event: done\ndata: {"toolCalls":[]}',
      '',
      '',
    ].join('\n');
    const result = extractSseEvents(stream, false);
    expect(result.rest).toBe('');
    expect(result.events.map((event) => event.type)).toEqual([
      'session',
      'step',
      'delta',
      'reset',
      'delta',
      'done',
    ]);
    expect(result.events[0]).toEqual({ type: 'session', sessionId: 'conv-9' });
    expect(result.events[2]).toEqual({ type: 'delta', content: '先看看' });
    expect(result.events[3]).toEqual({ type: 'reset' });
    expect(result.events[4]).toEqual({ type: 'delta', content: '最终回答' });
  });
});
