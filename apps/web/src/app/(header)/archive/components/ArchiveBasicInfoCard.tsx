import { createMemo } from 'solid-js';
import { Info } from '@lucide/solid';
import { DetailSectionCard } from '@/components/detail/DetailSectionCard';
import { DetailInfoList } from '@/components/detail/DetailInfoList';
import type { ArchiveMetadata } from '@/types/archive';
import { formatDate, formatFileSize } from '@/lib/utils/utils';
import { isTvArchiveMetadata } from '@/lib/utils/tv-media';

type Props = {
  metadata: ArchiveMetadata;
  t: (key: string) => string;
};

export function ArchiveBasicInfoCard(props: Props) {
  const isTvArchive = createMemo(() => isTvArchiveMetadata(props.metadata));

  const fileName = createMemo(() => [props.metadata.relative_path, props.metadata.filename].filter(Boolean).join('/') || props.t('archive.unknown'));
  const lastRead = createMemo(() => (
    props.metadata.lastreadtime
      ? new Date(props.metadata.lastreadtime * 1000).toLocaleDateString()
      : props.t('archive.neverRead')
  ));

  const items = createMemo(() => [
    { label: props.t('archive.fileName'), value: fileName(), title: fileName() },
    {
      label: isTvArchive() ? props.t('archive.episodeCount') : props.t('archive.pageCount'),
      value: props.metadata.pagecount ?? 0,
    },
    {
      label: props.t('archive.progress'),
      value: `${props.metadata.progress ?? 0}/${props.metadata.pagecount ?? 0}`,
    },
    {
      label: props.t('archive.releaseAt'),
      value: formatDate(props.metadata.release_at || '', props.t('archive.unknown')),
    },
    { label: props.t('archive.lastRead'), value: lastRead() },
    {
      label: props.t('archive.status'),
      value: props.metadata.isnew ? props.t('archive.statusNew') : props.t('archive.statusRead'),
    },
    {
      label: props.t('archive.fileSize'),
      value: formatFileSize(props.metadata.file_size || 0),
    },
    {
      label: props.t('archive.fileType'),
      value: props.metadata.archivetype ? props.metadata.archivetype.toUpperCase() : props.t('archive.unknown'),
    },
    {
      label: props.t('archive.createdAt'),
      value: formatDate(props.metadata.created_at || '', props.t('archive.unknown')),
    },
    {
      label: props.t('archive.updatedAt'),
      value: formatDate(props.metadata.updated_at || '', props.t('archive.unknown')),
    },
  ]);

  return (
    <DetailSectionCard
      title={
        <span class="flex items-center gap-2">
          <Info class="w-4 h-4" />
          {props.t('archive.basicInfo')}
        </span>
      }
      variant="glass"
    >
      <DetailInfoList items={items()} />
    </DetailSectionCard>
  );
}
