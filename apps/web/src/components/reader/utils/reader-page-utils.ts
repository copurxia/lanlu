import { ArchiveService } from '@/lib/services/archive-service';
import type { MetadataPageAttachment } from '@/types/archive';

export function formatVideoClock(seconds: number): string {
  const safe = Number.isFinite(seconds) && seconds > 0 ? Math.floor(seconds) : 0;
  const h = Math.floor(safe / 3600);
  const m = Math.floor((safe % 3600) / 60);
  const s = safe % 60;
  if (h > 0) {
    return `${h}:${String(m).padStart(2, '0')}:${String(s).padStart(2, '0')}`;
  }
  return `${m}:${String(s).padStart(2, '0')}`;
}

export function getPagePathFileName(path?: string | null): string {
  const normalized = String(path || '').trim().replace(/\\/g, '/');
  if (!normalized) return '';
  const segments = normalized.split('/');
  return segments[segments.length - 1] || normalized;
}

export function computeCommonPrefixLength(values: string[]): number {
  if (values.length <= 1) return 0;
  const first = values[0] || '';
  let index = 0;
  while (index < first.length) {
    const ch = first[index];
    if (values.some((value) => index >= value.length || value[index] !== ch)) break;
    index += 1;
  }
  return index;
}

export function computeCommonSuffixLength(values: string[], prefixLength: number): number {
  if (values.length <= 1) return 0;
  const first = values[0] || '';
  let offset = 0;
  while (offset < first.length - prefixLength) {
    const firstIndex = first.length - 1 - offset;
    const ch = first[firstIndex];
    if (
      values.some((value) => {
        const valueIndex = value.length - 1 - offset;
        return valueIndex < prefixLength || valueIndex < 0 || value[valueIndex] !== ch;
      })
    ) {
      break;
    }
    offset += 1;
  }
  return offset;
}

export function buildSourceOptionLabels(
  page: {
    sources?: Array<{ title?: string; path: string }>;
  }
): string[] {
  const fileNames = (page.sources || []).map((source, sourceIndex) => {
    return getPagePathFileName(source.path) || String(source.title || '').trim() || `Source ${sourceIndex + 1}`;
  });
  if (fileNames.length <= 1) return fileNames;

  const prefixLength = computeCommonPrefixLength(fileNames);
  const suffixLength = computeCommonSuffixLength(fileNames, prefixLength);
  const candidateLabels = fileNames.map((fileName, sourceIndex) => {
    const endIndex = Math.max(prefixLength, fileName.length - suffixLength);
    const diff = fileName.slice(prefixLength, endIndex).trim().replace(/^[\s._-]+|[\s._-]+$/g, '');
    return diff || fileName || `Source ${sourceIndex + 1}`;
  });

  const uniqueCount = new Set(candidateLabels).size;
  const tooShort = candidateLabels.some((label) => label.length < 2);
  if (uniqueCount !== candidateLabels.length || tooShort) {
    return fileNames;
  }
  return candidateLabels;
}

export function buildSubtitleOptionLabel(attachment: MetadataPageAttachment, subtitleIndex: number): string {
  const language = String(attachment.language || '').trim();
  const kind = String(attachment.kind || '').trim().toLowerCase();
  const name = String(attachment.name || '').trim();
  if (language && kind) return `${language} · ${kind}`;
  if (language) return language;
  if (name && kind && !name.toLowerCase().endsWith(`.${kind}`)) return `${name} · ${kind}`;
  if (name) return name;
  if (kind) return kind;
  return `Subtitle ${subtitleIndex + 1}`;
}

export function buildLyricsOptionLabel(attachment: MetadataPageAttachment, lyricsIndex: number): string {
  const name = String(attachment.name || '').trim();
  if (name) return name;
  const language = String(attachment.language || '').trim();
  if (language) return language;
  return `Lyrics ${lyricsIndex + 1}`;
}

export function buildSubtitleSourceKey(pageIndex: number, sourceIndex: number): string {
  return `${pageIndex}:${sourceIndex}`;
}

export function resolvePageWithSource<
  T extends {
    type: 'image' | 'video' | 'audio' | 'html';
    title?: string;
    metadata?: {
      title?: string;
      description?: string;
      thumb_asset_id?: number;
      thumb?: string;
      attachments?: MetadataPageAttachment[];
      release_at?: string;
    };
    defaultSource?: {
      id: string;
      path: string;
      url: string;
      type: 'image' | 'video' | 'audio' | 'html';
      title?: string;
      metadata?: {
        title?: string;
        description?: string;
        thumb_asset_id?: number;
        thumb?: string;
        attachments?: MetadataPageAttachment[];
        release_at?: string;
      };
    };
    sources?: Array<{
      id: string;
      path: string;
      url: string;
      type: 'image' | 'video' | 'audio' | 'html';
      title?: string;
      metadata?: {
        title?: string;
        description?: string;
        thumb_asset_id?: number;
        thumb?: string;
        attachments?: MetadataPageAttachment[];
        release_at?: string;
      };
    }>;
  }
>(page: T, sourceIndex?: number): T & {
  path: string;
  url: string;
  effectiveType: 'image' | 'video' | 'audio' | 'html';
  effectiveTitle?: string;
  effectiveMetadata?: T['metadata'];
} {
  const source = ArchiveService.getPageSource(page as any, sourceIndex);
  return {
    ...page,
    path: source?.path || '',
    url: source?.url || '',
    effectiveType: source?.type || page.type,
    effectiveTitle: source?.title || page.title,
    effectiveMetadata: source?.metadata || page.metadata,
  };
}

export function measureElementContentWidth(el: HTMLElement | null): number {
  if (!el) return 0;
  const styles = window.getComputedStyle(el);
  const paddingLeft = Number.parseFloat(styles.paddingLeft || '0');
  const paddingRight = Number.parseFloat(styles.paddingRight || '0');
  return Math.max(0, Math.round(el.clientWidth - paddingLeft - paddingRight));
}

