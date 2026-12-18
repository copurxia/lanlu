import { createSignal, For } from 'solid-js';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Textarea } from '@/components/ui/textarea';
import { Checkbox } from '@/components/ui/checkbox';
import { Spinner } from '@/components/ui/spinner';
import { Dialog, DialogBody, DialogContent, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select';
import { ChunkedUploadService } from '@/lib/services/chunked-upload-service';
import { toast } from '@/lib/ui/feedback';
import { logger } from '@/lib/utils/logger';
import type { MetadataPageAttachment } from '@/types/archive';
import { ImagePlus, Plus, Trash2, Upload } from '@lucide/solid';

const SLOT_OPTIONS = [
  { value: 'lyrics', labelKey: 'reader.pageEditSlotLyrics' },
  { value: 'subtitle', labelKey: 'reader.pageEditSlotSubtitle' },
  { value: 'font', labelKey: 'reader.pageEditSlotFont' },
  { value: 'attachment', labelKey: 'reader.pageEditSlotAttachment' },
];
const KIND_OPTIONS = ['lrc', 'vtt', 'srt', 'ass', 'ttml', 'txt', 'otf', 'ttf', 'woff2'];

export type PageEditData = {
  title: string;
  description: string;
  thumb: string;
  release_at: string;
  order_index: number;
  hidden_in_files: boolean;
  attachments: MetadataPageAttachment[];
};

type Props = {
  open: boolean;
  onOpenChange: (next: boolean) => void;
  pageNumber: number;
  title: string;
  description: string;
  thumb: string;
  releaseAt: string;
  orderIndex: number;
  hiddenInFiles: boolean;
  attachments: MetadataPageAttachment[];
  isSaving: boolean;
  onSave: (data: PageEditData) => void;
  t: (key: string) => string;
};

function emptyAttachment(): MetadataPageAttachment {
  return { slot: 'lyrics', name: '' };
}

function uploadAttachFile(attachIndex: number, callback: (assetId: string) => void, t: (k: string) => string) {
  const input = document.createElement('input');
  input.type = 'file';
  input.accept = '*/*';

  input.onchange = async (event) => {
    const e = event as unknown as Event;
    const target = e.target as HTMLInputElement;
    const file = target.files?.[0];
    if (!file) return;

    try {
      const result = await ChunkedUploadService.uploadWithChunks(
        file,
        {
          targetType: 'metadata_asset',
          overwrite: true,
          contentType: file.type || 'application/octet-stream',
        },
        { onProgress: () => {}, onChunkComplete: () => {}, onError: () => {} }
      );
      if (!result.success) throw new Error(result.error || t('archive.assetUploadFailed'));

      const assetId = Number(result.data?.assetId ?? 0);
      if (!Number.isFinite(assetId) || assetId <= 0) throw new Error(t('archive.assetUploadFailed'));

      callback(String(Math.trunc(assetId)));
      toast.success(t('archive.assetUploadSuccess'));
    } catch (error) {
      logger.operationFailed('upload page attachment', error);
      toast.error(t('archive.assetUploadFailed'));
    }
  };

  document.body.appendChild(input);
  input.click();
}

function AttachmentRow(props: {
  att: MetadataPageAttachment;
  index: number;
  disabled: boolean;
  onUpdate: (i: number, att: MetadataPageAttachment) => void;
  onRemove: (i: number) => void;
  onUpload: (i: number) => void;
  uploading: boolean;
  t: (key: string) => string;
}) {
  const update = (patch: Partial<MetadataPageAttachment>) => {
    props.onUpdate(props.index, { ...props.att, ...patch });
  };

  const rowDisabled = () => props.disabled || props.uploading;
  const hasFile = () => (props.att.asset_id ? props.att.asset_id > 0 : false);

  return (
    <div class="rounded-md border border-border/60 bg-muted/20 p-3 space-y-2">
      <div class="grid grid-cols-2 gap-2">
        <div>
          <label class="text-[11px] text-muted-foreground block mb-0.5">{props.t('reader.pageEditAttachmentSlot')}</label>
          <Select
            value={props.att.slot}
            onValueChange={(value: string) => update({ slot: value })}
            disabled={rowDisabled()}
          >
            <SelectTrigger class="h-8 text-xs">
              <SelectValue />
            </SelectTrigger>
            <SelectContent>
              <For each={SLOT_OPTIONS}>
                {(opt) => (
                  <SelectItem value={opt.value}>
                    {props.t(opt.labelKey)}
                  </SelectItem>
                )}
              </For>
            </SelectContent>
          </Select>
        </div>
        <div>
          <label class="text-[11px] text-muted-foreground block mb-0.5">{props.t('reader.pageEditAttachmentName')}</label>
          <Input
            value={props.att.name}
            onChange={(e: any) => update({ name: e.target.value })}
            disabled={rowDisabled()}
            class="h-8 text-xs"
          />
        </div>
        <div>
          <label class="text-[11px] text-muted-foreground block mb-0.5">{props.t('reader.pageEditAttachmentKind')}</label>
          <input
            list={`attach-kind-${props.index}`}
            value={props.att.kind || ''}
            onInput={(e) => update({ kind: e.currentTarget.value || undefined })}
            disabled={rowDisabled()}
            class="flex h-8 w-full rounded border border-input bg-background px-2 py-1 text-xs ring-offset-background placeholder:text-muted-foreground focus-visible:outline-hidden focus-visible:ring-1 focus-visible:ring-ring disabled:cursor-not-allowed disabled:opacity-50"
          />
          <datalist id={`attach-kind-${props.index}`}>
            <For each={KIND_OPTIONS}>{(k) => <option value={k} />}</For>
          </datalist>
        </div>
        <div>
          <label class="text-[11px] text-muted-foreground block mb-0.5">{props.t('reader.pageEditAttachmentLanguage')}</label>
          <Input
            value={props.att.language || ''}
            onChange={(e: any) => update({ language: e.target.value || undefined })}
            disabled={rowDisabled()}
            placeholder="zh"
            class="h-8 text-xs"
          />
        </div>
      </div>

      <div class="flex items-center justify-between gap-2">
        <span class="text-[11px] text-muted-foreground">
          {hasFile() ? `✓ asset#${props.att.asset_id}` : props.t('reader.pageEditAttachmentNoFile')}
        </span>
        <div class="flex items-center gap-1">
          <Button
            type="button"
            variant="ghost"
            size="sm"
            onClick={() => props.onUpload(props.index)}
            disabled={rowDisabled()}
            class="h-7 text-xs gap-1"
          >
            {props.uploading ? <Spinner class="h-3 w-3" /> : <Upload class="h-3 w-3" />}
            {props.t('reader.pageEditAttachmentUpload')}
          </Button>
          <Button
            type="button"
            variant="ghost"
            size="sm"
            onClick={() => props.onRemove(props.index)}
            disabled={rowDisabled()}
            class="h-7 text-xs text-destructive hover:text-destructive gap-1"
          >
            <Trash2 class="h-3 w-3" />
          </Button>
        </div>
      </div>
    </div>
  );
}

export function ReaderPageEditDialog(props: Props) {
  const [title, setTitle] = createSignal(props.title);
  const [description, setDescription] = createSignal(props.description);
  const [thumb, setThumb] = createSignal(props.thumb);
  const [releaseAt, setReleaseAt] = createSignal(props.releaseAt);
  const [orderIndexStr, setOrderIndexStr] = createSignal(
    props.orderIndex > 0 ? String(props.orderIndex) : ''
  );
  const [hiddenInFiles, setHiddenInFiles] = createSignal(props.hiddenInFiles);
  const [attachments, setAttachments] = createSignal<MetadataPageAttachment[]>(props.attachments);
  const [uploadingThumb, setUploadingThumb] = createSignal(false);
  const [thumbLoadError, setThumbLoadError] = createSignal(false);

  const updateAttachment = (index: number, att: MetadataPageAttachment) => {
    setAttachments((prev) => prev.map((a, i) => (i === index ? att : a)));
  };

  const removeAttachment = (index: number) => {
    setAttachments((prev) => prev.filter((_, i) => i !== index));
  };

  const addAttachment = () => {
    setAttachments((prev) => [...prev, emptyAttachment()]);
  };

  const uploadAttachmentFile = (index: number) => {
    uploadAttachFile(index, (assetId) => {
      setAttachments((prev) =>
        prev.map((a, i) =>
          i === index ? { ...a, asset_id: Number(assetId) } : a
        )
      );
    }, props.t);
  };

  const handleThumbUpload = () => {
    const input = document.createElement('input');
    input.type = 'file';
    input.accept = 'image/*';

    input.onchange = async (event) => {
      const e = event as unknown as Event;
      const target = e.target as HTMLInputElement;
      const file = target.files?.[0];
      if (!file) return;

      setUploadingThumb(true);
      try {
        const result = await ChunkedUploadService.uploadWithChunks(
          file,
          {
            targetType: 'metadata_asset',
            overwrite: true,
            contentType: file.type || 'application/octet-stream',
          },
          { onProgress: () => {}, onChunkComplete: () => {}, onError: () => {} }
        );
        if (!result.success) throw new Error(result.error || props.t('archive.assetUploadFailed'));

        const assetId = Number(result.data?.assetId ?? 0);
        if (!Number.isFinite(assetId) || assetId <= 0) throw new Error(props.t('archive.assetUploadFailed'));

        setThumb(`/api/assets/${Math.trunc(assetId)}`);
        setThumbLoadError(false);
        toast.success(props.t('archive.assetUploadSuccess'));
      } catch (error) {
        logger.operationFailed('upload page thumb', error);
        toast.error(props.t('archive.assetUploadFailed'));
      } finally {
        setUploadingThumb(false);
      }
    };

    document.body.appendChild(input);
    input.click();
  };

  const handleClearThumb = () => {
    setThumb('');
    setThumbLoadError(false);
  };

  const handleSave = () => {
    const orderIndex = parseInt(orderIndexStr(), 10);
    props.onSave({
      title: title(),
      description: description(),
      thumb: thumb().trim(),
      release_at: releaseAt(),
      order_index: Number.isFinite(orderIndex) && orderIndex > 0 ? orderIndex : 0,
      hidden_in_files: hiddenInFiles(),
      attachments: attachments(),
    });
  };

  const disabled = () => props.isSaving || uploadingThumb();
  const thumbPreviewUrl = () => (thumb() && !thumbLoadError() ? thumb() : '');

  return (
    <Dialog open={props.open} onOpenChange={props.onOpenChange}>
      <DialogContent class="max-h-[85vh] overflow-y-auto">
        <DialogHeader>
          <DialogTitle>
            {props.t('reader.pageEdit')} — {props.t('reader.pageAlt').replace('{page}', String(props.pageNumber))}
          </DialogTitle>
        </DialogHeader>
        <DialogBody>
          <div class="space-y-5">
            <div>
              <label class="text-sm font-medium">{props.t('reader.pageEditThumb')}</label>
              <div class="mt-1 rounded-md border border-border/60 overflow-hidden bg-muted/30">
                <div class="relative h-32 sm:h-36 group/thumb">
                  {thumbPreviewUrl() ? (
                    <img
                      src={thumbPreviewUrl()}
                      alt="thumbnail"
                      class="absolute inset-0 h-full w-full object-cover"
                      onError={() => setThumbLoadError(true)}
                    />
                  ) : (
                    <div class="absolute inset-0 flex items-center justify-center text-muted-foreground/50 text-xs">
                      {props.t('archive.noCover')}
                    </div>
                  )}

                  <div class="absolute inset-0 bg-linear-to-t from-black/40 to-transparent opacity-0 group-hover/thumb:opacity-100 transition-opacity" />

                  <div class="absolute right-2 top-2 z-10 flex items-center gap-1.5 opacity-0 group-hover/thumb:opacity-100 transition-opacity [@media(hover:none)]:opacity-100">
                    <Button
                      type="button"
                      variant="outline"
                      size="icon"
                      onClick={handleThumbUpload}
                      disabled={disabled()}
                      class="h-8 w-8 rounded-full border-white/20 bg-background/85 shadow-xs backdrop-blur-xs"
                      title={props.t('archive.assetUploadCover')}
                    >
                      {uploadingThumb() ? (
                        <Spinner class="h-3.5 w-3.5" />
                      ) : (
                        <ImagePlus class="h-4 w-4" />
                      )}
                    </Button>
                    {thumb() ? (
                      <Button
                        type="button"
                        variant="outline"
                        size="icon"
                        onClick={handleClearThumb}
                        disabled={disabled()}
                        class="h-8 w-8 rounded-full border-white/20 bg-background/85 shadow-xs backdrop-blur-xs text-destructive hover:text-destructive"
                        title={props.t('common.clear')}
                      >
                        <Trash2 class="h-4 w-4" />
                      </Button>
                    ) : null}
                  </div>
                </div>
              </div>
            </div>

            <div>
              <label class="text-sm font-medium">{props.t('reader.pageEditTitle')}</label>
              <Input
                value={title()}
                onChange={(e: any) => setTitle(e.target.value)}
                placeholder={props.t('reader.pageEditTitlePlaceholder')}
                disabled={disabled()}
              />
            </div>
            <div>
              <label class="text-sm font-medium">{props.t('reader.pageEditDescription')}</label>
              <Textarea
                value={description()}
                onChange={(e: any) => setDescription(e.target.value)}
                placeholder={props.t('reader.pageEditDescriptionPlaceholder')}
                rows={3}
                disabled={disabled()}
              />
            </div>
            <div class="grid grid-cols-2 gap-4">
              <div>
                <label class="text-sm font-medium">{props.t('archive.releaseAt')}</label>
                <Input
                  type="date"
                  value={releaseAt()}
                  onChange={(e: any) => setReleaseAt(e.target.value)}
                  disabled={disabled()}
                />
              </div>
              <div>
                <label class="text-sm font-medium">{props.t('reader.pageEditOrderIndex')}</label>
                <Input
                  type="number"
                  value={orderIndexStr()}
                  onChange={(e: any) => setOrderIndexStr(e.target.value)}
                  placeholder="0"
                  min={0}
                  disabled={disabled()}
                />
              </div>
            </div>
            <div class="flex items-center gap-2">
              <Checkbox
                id="hidden-in-files"
                checked={hiddenInFiles()}
                onCheckedChange={(checked: boolean) => setHiddenInFiles(checked === true)}
                disabled={disabled()}
              />
              <label for="hidden-in-files" class="text-sm cursor-pointer select-none">
                {props.t('reader.pageEditHiddenInFiles')}
              </label>
            </div>

            <div>
              <label class="text-sm font-medium">{props.t('reader.pageEditAttachments')}</label>
              <div class="mt-2 space-y-2">
                <For each={attachments()} keyed={false}>
                  {(att, i) => (
                    <AttachmentRow
                      att={att()}
                      index={i}
                      disabled={disabled()}
                      onUpdate={updateAttachment}
                      onRemove={removeAttachment}
                      onUpload={uploadAttachmentFile}
                      uploading={false}
                      t={props.t}
                    />
                  )}
                </For>
                <Button
                  type="button"
                  variant="outline"
                  size="sm"
                  onClick={addAttachment}
                  disabled={disabled()}
                  class="w-full h-8 text-xs gap-1"
                >
                  <Plus class="h-3.5 w-3.5" />
                  {props.t('reader.pageEditAttachmentAdd')}
                </Button>
              </div>
            </div>
          </div>
        </DialogBody>
        <DialogFooter>
          <Button variant="outline" onClick={() => props.onOpenChange(false)} disabled={disabled()}>
            {props.t('common.cancel')}
          </Button>
          <Button onClick={handleSave} disabled={disabled()}>
            {props.isSaving ? props.t('common.saving') : props.t('common.save')}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
