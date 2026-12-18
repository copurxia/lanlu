import { describe, expect, it } from 'vitest';
import {
  buildLyricsOptionLabel,
  buildSourceOptionLabels,
  buildSubtitleOptionLabel,
  buildSubtitleSourceKey,
  formatVideoClock,
  getPagePathFileName,
} from './reader-page-utils';
import type { MetadataPageAttachment } from '@/types/archive';

const attachment = (overrides: Partial<MetadataPageAttachment> = {}): MetadataPageAttachment =>
  ({ slot: 'subtitle', name: '', ...overrides }) as MetadataPageAttachment;

describe('formatVideoClock', () => {
  it('formats minutes/seconds and hours', () => {
    expect(formatVideoClock(0)).toBe('0:00');
    expect(formatVideoClock(65)).toBe('1:05');
    expect(formatVideoClock(3725)).toBe('1:02:05');
  });

  it('clamps invalid values to zero', () => {
    expect(formatVideoClock(-5)).toBe('0:00');
    expect(formatVideoClock(Number.NaN)).toBe('0:00');
  });
});

describe('getPagePathFileName', () => {
  it('normalizes windows and posix paths', () => {
    expect(getPagePathFileName('dir\\sub\\page-001.png')).toBe('page-001.png');
    expect(getPagePathFileName('/a/b/page.jpg')).toBe('page.jpg');
    expect(getPagePathFileName('')).toBe('');
  });
});

describe('buildSourceOptionLabels', () => {
  it('derives minimal labels from common prefix/suffix', () => {
    expect(
      buildSourceOptionLabels({
        sources: [
          { path: '/volume/scan-en-01.jpg', title: 'English' },
          { path: '/volume/scan-zh-01.jpg', title: 'Chinese' },
        ],
      })
    ).toEqual(['en', 'zh']);
  });

  it('falls back to file names when diffs collide', () => {
    expect(
      buildSourceOptionLabels({
        sources: [
          { path: '/a/one.jpg' },
          { path: '/b/one.jpg' },
        ],
      })
    ).toEqual(['one.jpg', 'one.jpg']);
  });
});

describe('subtitle and lyrics labels', () => {
  it('builds subtitle labels from language/kind/name', () => {
    expect(buildSubtitleOptionLabel(attachment({ language: 'en', kind: 'vtt' }), 0)).toBe('en · vtt');
    expect(buildSubtitleOptionLabel(attachment({ language: 'zh' }), 0)).toBe('zh');
    expect(buildSubtitleOptionLabel(attachment({ name: 'track.ass', kind: 'ass' }), 0)).toBe('track.ass');
    expect(buildSubtitleOptionLabel(attachment(), 2)).toBe('Subtitle 3');
  });

  it('builds lyrics labels and source keys', () => {
    expect(buildLyricsOptionLabel(attachment({ name: 'theme' }), 0)).toBe('theme');
    expect(buildLyricsOptionLabel(attachment({ language: 'ja' }), 1)).toBe('ja');
    expect(buildLyricsOptionLabel(attachment(), 1)).toBe('Lyrics 2');
    expect(buildSubtitleSourceKey(3, 1)).toBe('3:1');
  });
});
