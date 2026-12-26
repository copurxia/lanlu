import { createMemo, createSignal, createTrackedEffect, For, Show } from 'solid-js';
import { Card, CardContent } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Badge } from '@/components/ui/badge';
import { Textarea } from '@/components/ui/textarea';
import { Tabs, TabsContent, TabsList, TabsTrigger } from '@/components/ui/tabs';
import { Dialog, DialogBody, DialogContent, DialogFooter } from '@/components/ui/dialog';
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select';
import { Tag, Plus, Search, Download, Upload, Edit2, Trash2, Image as ImageIcon, ImagePlus } from '@lucide/solid';
import { useAuth } from '@/contexts/AuthContext';
import { useLanguage } from '@/contexts/LanguageContext';
import { TagService, type Tag as ServiceTag } from '@/lib/services/tag-service';
import { useToast } from '@/hooks/use-toast';
import { useConfirmContext } from '@/contexts/ConfirmProvider';
import { RawImage } from '@/components/ui/raw-image';
import { extractApiError } from '@/lib/utils/api-utils';

interface TagItem {
  id: number;
  namespace: string;
  name: string;
  translations: Record<string, { text: string; intro: string }>;
  links: string;
  iconAssetId?: number;
  backgroundAssetId?: number;
  createdAt?: string;
  updatedAt?: string;
}

interface CreateTagForm {
  namespace: string;
  name: string;
  zhText: string;
  zhIntro: string;
  enText: string;
  enIntro: string;
  links: string;
}

interface EditTagForm {
  id: number;
  namespace: string;
  name: string;
  zhText: string;
  zhIntro: string;
  enText: string;
  enIntro: string;
  links: string;
}

type TagForm = CreateTagForm | EditTagForm;

function toTagItem(tag: ServiceTag): TagItem {
  return {
    id: tag.id,
    namespace: tag.namespace,
    name: tag.name,
    translations: tag.translations,
    links: tag.links,
    iconAssetId: tag.iconAssetId,
    backgroundAssetId: tag.backgroundAssetId,
    createdAt: tag.created_at,
    updatedAt: tag.updated_at,
  };
}

export default function TagsSettingsPage() {
  const { t } = useLanguage();
  const auth = useAuth();
  const { success, error: showError } = useToast();
  const { confirm } = useConfirmContext();

  const [loading, setLoading] = createSignal(false);

  // Tags list
  const [tags, setTags] = createSignal<TagItem[]>([]);
  const [tagsLoading, setTagsLoading] = createSignal(false);
  const [totalTags, setTotalTags] = createSignal(0);
  const [currentPage, setCurrentPage] = createSignal(1);
  const pageSize = 20;
  const [iconUploadingTagId, setIconUploadingTagId] = createSignal<number | null>(null);
  const [backgroundUploadingTagId, setBackgroundUploadingTagId] = createSignal<number | null>(null);

  // Filters
  const [searchQuery, setSearchQuery] = createSignal('');
  const [selectedNamespace, setSelectedNamespace] = createSignal<string>('all');

  // Namespaces
  const [namespaces, setNamespaces] = createSignal<string[]>([]);

  // Create form
  const [createForm, setCreateForm] = createSignal<CreateTagForm>({
    namespace: '',
    name: '',
    zhText: '',
    zhIntro: '',
    enText: '',
    enIntro: '',
    links: '',
  });

  // Edit dialog
  const [editDialogOpen, setEditDialogOpen] = createSignal(false);
  const [editingTag, setEditingTag] = createSignal<TagItem | null>(null);
  const [editForm, setEditForm] = createSignal<EditTagForm>({
    id: 0,
    namespace: '',
    name: '',
    zhText: '',
    zhIntro: '',
    enText: '',
    enIntro: '',
    links: '',
  });

  // Check if current user is admin
  const isAdmin = createMemo(() => {
    return auth.isAuthenticated && auth.user?.isAdmin === true;
  });

  const getErrorMessage = (error: unknown, fallback: string) => extractApiError(error, fallback);

  // Load tags
  const loadTags = async (isCancelled?: () => boolean) => {
    if (!auth.isAuthenticated) return;
    setTagsLoading(true);
    try {
      const params: { limit: number; offset: number; q?: string; namespace?: string } = {
        limit: pageSize,
        offset: (currentPage() - 1) * pageSize,
      };
      const q = searchQuery();
      if (q) params.q = q;
      const ns = selectedNamespace();
      if (ns && ns !== 'all') params.namespace = ns;

      const response = await TagService.list(params);
      if (isCancelled?.()) return;
      setTags(response.items || []);
      setTotalTags(response.total || 0);
    } catch (e) {
      if (!isCancelled?.()) showError(getErrorMessage(e, t('settings.tagLoadFailed')));
    } finally {
      if (!isCancelled?.()) setTagsLoading(false);
    }
  };

  // Load namespaces
  const loadNamespaces = async (isCancelled?: () => boolean) => {
    try {
      const ns = await TagService.listNamespaces();
      if (!isCancelled?.()) setNamespaces(ns);
    } catch {
      // Silent fail for namespaces
    }
  };

  createTrackedEffect(() => {
    if (!auth.isAuthenticated) return;
    currentPage();
    searchQuery();
    selectedNamespace();
    let cancelled = false;
    void loadTags(() => cancelled);
    void loadNamespaces(() => cancelled);
    return () => {
      cancelled = true;
    };
  });

  const handleCreateTag = async () => {
    const form = createForm();
    if (!form.namespace.trim() || !form.name.trim()) {
      showError(t('settings.tagNamespaceNameRequired'));
      return;
    }

    setLoading(true);

    try {
      const translations: Record<string, { text: string; intro: string }> = {};
      if (form.zhText || form.zhIntro) {
        translations.zh = {
          text: form.zhText,
          intro: form.zhIntro,
        };
      }
      if (form.enText || form.enIntro) {
        translations.en = {
          text: form.enText,
          intro: form.enIntro,
        };
      }

      await TagService.adminCreate({
        namespace: form.namespace.trim(),
        name: form.name.trim(),
        translations,
        links: form.links,
      });

      setCreateForm({
        namespace: '',
        name: '',
        zhText: '',
        zhIntro: '',
        enText: '',
        enIntro: '',
        links: '',
      });
      await loadTags();
      await loadNamespaces();
      success(t('settings.tagCreatedSuccess'));
    } catch (e) {
      showError(getErrorMessage(e, t('settings.tagCreateFailed')));
    } finally {
      setLoading(false);
    }
  };

  const handleEditTag = (tag: TagItem) => {
    setEditingTag(tag);
    setEditForm({
      id: tag.id,
      namespace: tag.namespace,
      name: tag.name,
      zhText: tag.translations.zh?.text || '',
      zhIntro: tag.translations.zh?.intro || '',
      enText: tag.translations.en?.text || '',
      enIntro: tag.translations.en?.intro || '',
      links: tag.links || '',
    });
    setEditDialogOpen(true);
  };

  const handleUpdateTag = async () => {
    const form = editForm();
    if (!form.namespace.trim() || !form.name.trim()) {
      showError(t('settings.tagNamespaceNameRequired'));
      return;
    }

    setLoading(true);

    try {
      const translations: Record<string, { text: string; intro: string }> = {};
      if (form.zhText || form.zhIntro) {
        translations.zh = {
          text: form.zhText,
          intro: form.zhIntro,
        };
      }
      if (form.enText || form.enIntro) {
        translations.en = {
          text: form.enText,
          intro: form.enIntro,
        };
      }

      await TagService.adminUpdate(form.id, {
        translations,
        links: form.links,
      });

      setEditDialogOpen(false);
      setEditingTag(null);
      await loadTags();
      await loadNamespaces();
      success(t('settings.tagUpdatedSuccess'));
    } catch (e) {
      showError(getErrorMessage(e, t('settings.tagUpdateFailed')));
    } finally {
      setLoading(false);
    }
  };

  const handleDeleteTag = async (tagId: number) => {
    const confirmed = await confirm({
      title: t('settings.tagDeleteConfirmTitle'),
      description: t('settings.tagDeleteConfirm'),
      confirmText: t('common.delete'),
      cancelText: t('common.cancel'),
      variant: 'destructive',
    });

    if (!confirmed) return;

    setLoading(true);
    try {
      await TagService.adminDelete(tagId);
      await loadTags();
      success(t('settings.tagDeletedSuccess'));
    } catch (e) {
      showError(getErrorMessage(e, t('settings.tagDeleteFailed')));
    } finally {
      setLoading(false);
    }
  };

  const handleUploadTagIconClick = (tag: TagItem) => {
    // Create a new file input each time to avoid browser "remembering" previous selections.
    const input = document.createElement('input');
    input.type = 'file';
    input.accept = 'image/*';
    input.style.display = 'none';

    input.onchange = async (e) => {
      const target = e.target as HTMLInputElement;
      const file = target.files?.[0];
      if (!file) {
        document.body.removeChild(input);
        return;
      }

      setIconUploadingTagId(tag.id);
      try {
        await TagService.adminUploadIcon(tag.id, file);
        await loadTags();
        // Keep the edit dialog preview in sync.
        const updated = await TagService.getById(tag.id);
        if (updated) {
          setEditingTag((prev) => (prev && prev.id === tag.id ? toTagItem(updated) : prev));
        }
        success(t('settings.tagIconUpdatedSuccess'));
      } catch (err) {
        showError(getErrorMessage(err, t('settings.tagIconUpdateFailed')));
      } finally {
        setIconUploadingTagId(null);
        document.body.removeChild(input);
      }
    };

    document.body.appendChild(input);
    input.click();
  };

  const handleUploadTagBackgroundClick = (tag: TagItem) => {
    const input = document.createElement('input');
    input.type = 'file';
    input.accept = 'image/*';
    input.style.display = 'none';

    input.onchange = async (e) => {
      const target = e.target as HTMLInputElement;
      const file = target.files?.[0];
      if (!file) {
        document.body.removeChild(input);
        return;
      }

      setBackgroundUploadingTagId(tag.id);
      try {
        await TagService.adminUploadBackground(tag.id, file);
        await loadTags();
        // Keep the edit dialog preview in sync.
        const updated = await TagService.getById(tag.id);
        if (updated) {
          setEditingTag((prev) => (prev && prev.id === tag.id ? toTagItem(updated) : prev));
        }
        success(t('settings.tagBackgroundUpdatedSuccess'));
      } catch (err) {
        showError(getErrorMessage(err, t('settings.tagBackgroundUpdateFailed')));
      } finally {
        setBackgroundUploadingTagId(null);
        document.body.removeChild(input);
      }
    };

    document.body.appendChild(input);
    input.click();
  };

  const handleExport = async () => {
    try {
      const data = await TagService.adminExport();
      const blob = new Blob([JSON.stringify(data, null, 2)], { type: 'application/json' });
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = `tags-export-${new Date().toISOString().split('T')[0]}.json`;
      document.body.appendChild(a);
      a.click();
      document.body.removeChild(a);
      URL.revokeObjectURL(url);
      success(t('settings.tagExportSuccess'));
    } catch (e) {
      showError(getErrorMessage(e, t('settings.tagExportFailed')));
    }
  };

  const handleImportClick = () => {
    // Create a new file input element each time to reset the browser's file memory
    const input = document.createElement('input');
    input.type = 'file';
    input.accept = '.json';
    input.style.display = 'none';

    input.onchange = async (e) => {
      const target = e.target as HTMLInputElement;
      const file = target.files?.[0];
      if (!file) return;

      const confirmed = await confirm({
        title: t('settings.tagImportConfirmTitle'),
        description: t('settings.tagImportConfirm'),
        confirmText: t('common.import'),
        cancelText: t('common.cancel'),
      });

      if (!confirmed) {
        // Remove the temporary input
        document.body.removeChild(input);
        return;
      }

      setLoading(true);
      try {
        // Init import job
        const initResp = await TagService.adminImportInit();
        const job = initResp.job;

        // Upload file
        await TagService.adminImportUpload(job, file, initResp.chunk_size);

        await loadTags();
        await loadNamespaces();
        success(t('settings.tagImportStarted', { job }));
      } catch (e) {
        showError(getErrorMessage(e, t('settings.tagImportFailed')));
      } finally {
        setLoading(false);
        // Remove the temporary input
        document.body.removeChild(input);
      }
    };

    document.body.appendChild(input);
    input.click();
  };

  const getPageItems = () => {
    const totalPages = Math.ceil(totalTags() / pageSize);
    const pages: (number | string)[] = [];
    const maxVisible = 5;
    const current = currentPage();

    if (totalPages <= maxVisible + 2) {
      for (let i = 1; i <= totalPages; i++) pages.push(i);
    } else {
      pages.push(1);
      if (current > 3) pages.push('...');

      const start = Math.max(2, current - 1);
      const end = Math.min(totalPages - 1, current + 1);
      for (let i = start; i <= end; i++) pages.push(i);

      if (current < totalPages - 2) pages.push('...');
      pages.push(totalPages);
    }

    return pages;
  };

  const loginFallback = (
    <div class="space-y-6">
      <div class="flex items-center justify-between">
        <div class="space-y-1">
          <h2 class="text-xl font-semibold flex items-center gap-2">
            <Tag class="w-5 h-5" />
            {t('settings.tags')}
          </h2>
          <p class="text-sm text-muted-foreground">{t('auth.loginToManageTokens')}</p>
        </div>
      </div>
      <Card>
        <CardContent class="pt-6 space-y-4">
          {/* Empty content */}
        </CardContent>
      </Card>
    </div>
  );

  const deniedFallback = (
    <div class="space-y-6">
      <div class="flex items-center justify-between">
        <div class="space-y-1">
          <h2 class="text-xl font-semibold flex items-center gap-2">
            <Tag class="w-5 h-5" />
            {t('settings.tags')}
          </h2>
          <p class="text-sm text-muted-foreground">{t('common.accessDenied')}</p>
        </div>
      </div>
      <Card>
        <CardContent class="pt-6 space-y-4">
          {/* Empty content */}
        </CardContent>
      </Card>
    </div>
  );

  return (
    <Show when={auth.isAuthenticated} fallback={loginFallback}>
      <Show when={isAdmin()} fallback={deniedFallback}>
        <div class="space-y-6">
          <div class="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
            <div class="space-y-1">
              <h2 class="text-xl font-semibold flex items-center gap-2">
                <Tag class="w-5 h-5" />
                {t('settings.tags')}
              </h2>
              <p class="text-sm text-muted-foreground">{t('settings.tagsDescription')}</p>
            </div>
            <div class="flex gap-2 w-full sm:w-auto">
              <Button
                variant="outline"
                onClick={handleExport}
                disabled={loading()}
                class="flex-1 sm:flex-none flex items-center justify-center gap-2"
              >
                <Download class="w-4 h-4" />
                {t('common.export')}
              </Button>
              <Button
                variant="outline"
                onClick={handleImportClick}
                disabled={loading()}
                class="flex-1 sm:flex-none flex items-center justify-center gap-2"
              >
                <Upload class="w-4 h-4" />
                {t('common.import')}
              </Button>
            </div>
          </div>

          <div class="flex flex-col gap-2 sm:flex-row">
            <div class="relative flex-1 min-w-0">
              <Search class="absolute left-2 top-2.5 h-4 w-4 text-muted-foreground" />
              <Input
                placeholder={t('settings.tagSearchPlaceholder')}
                value={searchQuery()}
                onChange={(e: any) => {
                  setSearchQuery(e.target.value);
                  setCurrentPage(1);
                }}
                class="pl-8"
              />
            </div>
            <Select value={selectedNamespace()} onValueChange={(value: string) => {
              setSelectedNamespace(value);
              setCurrentPage(1);
            }}>
              <SelectTrigger class="w-full sm:w-[180px]">
                <SelectValue placeholder={t('settings.tagAllNamespaces')} />
              </SelectTrigger>
              <SelectContent>
                <SelectItem value="all">{t('settings.tagAllNamespaces')}</SelectItem>
                <For each={namespaces()}>
                  {(ns) => (
                    <SelectItem value={ns}>
                      {ns}
                    </SelectItem>
                  )}
                </For>
              </SelectContent>
            </Select>
            <Button
              variant="outline"
              onClick={() => {
                setSearchQuery('');
                setSelectedNamespace('all');
                setCurrentPage(1);
              }}
              class="w-full sm:w-auto"
            >
              {t('common.clear')}
            </Button>
          </div>

          {tagsLoading() ? (
            <p class="text-sm text-muted-foreground">{t('common.loading')}</p>
          ) : tags().length === 0 ? (
            <p class="text-sm text-muted-foreground">{t('settings.tagNoTags')}</p>
          ) : (
            <div class="space-y-2">
              <For each={tags()}>
                {(tag) => (
                  <div
                    class="relative overflow-hidden rounded-md border"
                  >
                    {tag.backgroundAssetId ? (
                      <div
                        class="absolute inset-0 bg-cover bg-center"
                        style={{ 'background-image': `url(/api/assets/${tag.backgroundAssetId})` }}
                      />
                    ) : null}
                    {tag.backgroundAssetId ? (
                      <div class="absolute inset-0 bg-linear-to-r from-background/95 via-background/85 to-background/70" />
                    ) : null}

                    <div class="relative p-3 flex items-start justify-between gap-3">
                      <div class="flex items-start gap-3 min-w-0">
                        <div class="flex items-start gap-2 shrink-0">
                          <div
                            class="h-10 w-10 rounded-md border bg-muted/30 overflow-hidden flex items-center justify-center"
                            aria-label={t('settings.tagChangeIcon')}
                            title={t('settings.tagChangeIcon')}
                          >
                            {tag.iconAssetId ? (
                              <RawImage
                                src={`/api/assets/${tag.iconAssetId}`}
                                alt={`${tag.namespace}:${tag.name}`}
                                class="h-full w-full object-cover"
                              />
                            ) : (
                              <ImageIcon class="h-5 w-5 text-muted-foreground" />
                            )}
                          </div>
                        </div>

                        <div class="min-w-0 space-y-1">
                          <div class="flex items-center gap-2 flex-wrap">
                            {tag.namespace && <Badge variant="secondary">{tag.namespace}</Badge>}
                            <span class="font-medium truncate">{tag.name}</span>
                          </div>
                        </div>
                      </div>
                      <div class="flex gap-2 shrink-0">
                        <Button
                          variant="outline"
                          size="sm"
                          onClick={() => handleEditTag(tag)}
                          disabled={loading()}
                          aria-label={t('common.edit')}
                          title={t('common.edit')}
                        >
                          <Edit2 class="w-4 h-4" />
                        </Button>
                        <Button
                          variant="destructive"
                          size="sm"
                          onClick={() => handleDeleteTag(tag.id)}
                          disabled={loading()}
                          aria-label={t('common.delete')}
                          title={t('common.delete')}
                        >
                          <Trash2 class="w-4 h-4" />
                        </Button>
                      </div>
                    </div>

                    <div class="relative px-3 pb-3 text-xs text-muted-foreground space-y-1 wrap-break-word">
                      {tag.translations.zh?.text && <div>中文: {tag.translations.zh.text}</div>}
                      {tag.translations.en?.text && <div>English: {tag.translations.en.text}</div>}
                      {tag.links && <div>Links: {tag.links}</div>}
                    </div>
                  </div>
                )}
              </For>
            </div>
          )}

          {totalTags() > pageSize && (
            <div class="flex items-center justify-between">
              <p class="text-sm text-muted-foreground">
                {t('settings.tagShowingRange', { from: ((currentPage() - 1) * pageSize) + 1, to: Math.min(currentPage() * pageSize, totalTags()), total: totalTags() })}
              </p>
              <div class="flex items-center gap-1">
                <Button
                  variant="outline"
                  size="sm"
                  onClick={() => setCurrentPage(1)}
                  disabled={currentPage() === 1 || loading()}
                >
                  «
                </Button>
                <Button
                  variant="outline"
                  size="sm"
                  onClick={() => setCurrentPage(prev => Math.max(1, prev - 1))}
                  disabled={currentPage() === 1 || loading()}
                >
                  ‹
                </Button>
                <For each={getPageItems()}>
                  {(page) => (
                    page === '...' ? (
                      <span class="px-2 text-muted-foreground">...</span>
                    ) : (
                      <Button
                        variant={currentPage() === page ? 'default' : 'outline'}
                        size="sm"
                        onClick={() => setCurrentPage(page as number)}
                        disabled={loading()}
                        class="min-w-[32px]"
                      >
                        {page}
                      </Button>
                    )
                  )}
                </For>
                <Button
                  variant="outline"
                  size="sm"
                  onClick={() => setCurrentPage(prev => Math.min(Math.ceil(totalTags() / pageSize), prev + 1))}
                  disabled={currentPage() * pageSize >= totalTags() || loading()}
                >
                  ›
                </Button>
                <Button
                  variant="outline"
                  size="sm"
                  onClick={() => setCurrentPage(Math.ceil(totalTags() / pageSize))}
                  disabled={currentPage() * pageSize >= totalTags() || loading()}
                >
                  »
                </Button>
              </div>
            </div>
          )}

          {/* Tag Dialog - Create/Edit */}
          <TagDialog
            open={editDialogOpen()}
            onOpenChange={(open) => {
              setEditDialogOpen(open);
              if (!open) {
                setEditingTag(null);
                setEditForm({
                  id: 0,
                  namespace: '',
                  name: '',
                  zhText: '',
                  zhIntro: '',
                  enText: '',
                  enIntro: '',
                  links: '',
                });
              }
            }}
            mode="edit"
            form={editForm()}
            setForm={(next) => setEditForm(next as EditTagForm)}
            editingTag={editingTag()}
            iconUploading={!!editingTag() && iconUploadingTagId() === editingTag()!.id}
            backgroundUploading={!!editingTag() && backgroundUploadingTagId() === editingTag()!.id}
            onUploadIcon={() => editingTag() && handleUploadTagIconClick(editingTag()!)}
            onUploadBackground={() => editingTag() && handleUploadTagBackgroundClick(editingTag()!)}
            loading={loading()}
            onSubmit={handleUpdateTag}
            onCreate={handleCreateTag}
            t={t}
          />
        </div>
      </Show>
    </Show>
  );
}

// Unified Tag Dialog Component for both Create and Edit
interface TagDialogProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  mode: 'create' | 'edit';
  form: TagForm;
  setForm: (form: TagForm) => void;
  editingTag?: TagItem | null;
  onUploadIcon?: () => void;
  onUploadBackground?: () => void;
  iconUploading?: boolean;
  backgroundUploading?: boolean;
  loading: boolean;
  onSubmit?: () => Promise<void>;
  onCreate?: () => Promise<void>;
  t: (key: string) => string;
}

function TagDialog(props: TagDialogProps) {
  const handleSubmit = async () => {
    if (props.mode === 'create') {
      await props.onCreate?.();
      if (!props.loading) {
        props.setForm({
          namespace: '',
          name: '',
          zhText: '',
          zhIntro: '',
          enText: '',
          enIntro: '',
          links: '',
        });
        props.onOpenChange(false);
      }
    } else {
      await props.onSubmit?.();
    }
  };

  const handleClose = () => {
    if (!props.loading) {
      props.onOpenChange(false);
      if (props.mode === 'create') {
        props.setForm({
          namespace: '',
          name: '',
          zhText: '',
          zhIntro: '',
          enText: '',
          enIntro: '',
          links: '',
        });
      }
    }
  };

  const isFormValid = () => !!(props.form.namespace && props.form.name);

  return (
    <>
      {props.mode === 'create' && (
        <Button
          onClick={() => props.onOpenChange(true)}
          class="flex items-center gap-2"
        >
          <Plus class="w-4 h-4" />
          {props.t('settings.createNewTag')}
        </Button>
      )}
      <Dialog
        open={props.open}
        onOpenChange={(nextOpen) => {
          if (!nextOpen) {
            handleClose();
          } else {
            props.onOpenChange(true);
          }
        }}
      >
        <DialogContent>
          <DialogBody class="space-y-4">
            {props.mode === 'create' ? (
              <p class="text-sm text-muted-foreground">{props.t('settings.createNewTagDescription')}</p>
            ) : null}

            <Show when={props.mode === 'edit' ? props.editingTag : null} keyed>
              {(editingTag) => (
                <div class="rounded-md border overflow-hidden">
                  <div
                    class="relative h-28 bg-muted/30 bg-cover bg-center"
                    style={{
                      'background-image': editingTag.backgroundAssetId
                        ? `url(/api/assets/${editingTag.backgroundAssetId})`
                        : undefined,
                    }}
                  >
                    {/* Improve legibility on busy backgrounds */}
                    <div class="absolute inset-0 bg-linear-to-t from-background/80 via-background/20 to-transparent" />

                    <Button
                      type="button"
                      variant="secondary"
                      size="sm"
                      onClick={props.onUploadBackground}
                      disabled={props.loading || props.backgroundUploading}
                      class="absolute top-2 right-2 flex items-center gap-2"
                    >
                      <ImagePlus class="w-4 h-4" />
                      {props.t('settings.tagChangeBackground')}
                    </Button>

                    <div class="absolute -bottom-6 left-3">
                      <div class="h-12 w-12 rounded-md border-2 border-background bg-muted/30 overflow-hidden shadow-sm flex items-center justify-center">
                        {editingTag.iconAssetId ? (
                          <RawImage
                            src={`/api/assets/${editingTag.iconAssetId}`}
                            alt={`${editingTag.namespace}:${editingTag.name}`}
                            class="h-full w-full object-cover"
                          />
                        ) : (
                          <ImageIcon class="h-5 w-5 text-muted-foreground" />
                        )}
                      </div>
                    </div>
                  </div>

                  <div class="pt-8 pb-3 px-3 flex items-center justify-between gap-2">
                    <div class="min-w-0">
                      <div class="text-sm font-medium truncate">
                        {editingTag.namespace}:{editingTag.name}
                      </div>
                      <div class="text-xs text-muted-foreground truncate">
                        {props.t('settings.tagChangeIcon')}
                      </div>
                    </div>
                    <Button
                      type="button"
                      variant="outline"
                      size="sm"
                      onClick={props.onUploadIcon}
                      disabled={props.loading || props.iconUploading}
                      class="flex items-center gap-2 shrink-0"
                    >
                      <ImageIcon class="w-4 h-4" />
                      {props.t('settings.tagChangeIcon')}
                    </Button>
                  </div>
                </div>
              )}
            </Show>

            <div class="grid gap-3 sm:grid-cols-2">
              <div class="space-y-2">
                <Label for="namespace">{props.t('settings.tagNamespace')} *</Label>
                <Input
                  id="namespace"
                  value={props.form.namespace}
                  onChange={(e: any) => props.setForm({ ...props.form, namespace: e.target.value })}
                  placeholder={props.t('settings.tagNamespacePlaceholder')}
                  disabled={props.loading}
                  maxLength={64}
                />
              </div>
              <div class="space-y-2">
                <Label for="name">{props.t('settings.tagName')} *</Label>
                <Input
                  id="name"
                  value={props.form.name}
                  onChange={(e: any) => props.setForm({ ...props.form, name: e.target.value })}
                  placeholder={props.t('settings.tagNamePlaceholder')}
                  disabled={props.loading}
                  maxLength={255}
                />
              </div>
            </div>

            <Tabs defaultValue="zh" class="w-full">
              <TabsList>
                <TabsTrigger value="zh">中文</TabsTrigger>
                <TabsTrigger value="en">English</TabsTrigger>
              </TabsList>
              <TabsContent value="zh" class="space-y-3">
                <div class="space-y-2">
                  <Label for="zhText">{props.t('settings.tagZhName')}</Label>
                  <Input
                    id="zhText"
                    value={props.form.zhText}
                    onChange={(e: any) => props.setForm({ ...props.form, zhText: e.target.value })}
                    placeholder={props.t('settings.tagZhNamePlaceholder')}
                    disabled={props.loading}
                  />
                </div>
                <div class="space-y-2">
                  <Label for="zhIntro">{props.t('settings.tagZhIntro')}</Label>
                  <Textarea
                    id="zhIntro"
                    value={props.form.zhIntro}
                    onChange={(e: any) => props.setForm({ ...props.form, zhIntro: e.target.value })}
                    placeholder={props.t('settings.tagZhIntroPlaceholder')}
                    disabled={props.loading}
                    rows={3}
                  />
                </div>
              </TabsContent>
              <TabsContent value="en" class="space-y-3">
                <div class="space-y-2">
                  <Label for="enText">{props.t('settings.tagEnName')}</Label>
                  <Input
                    id="enText"
                    value={props.form.enText}
                    onChange={(e: any) => props.setForm({ ...props.form, enText: e.target.value })}
                    placeholder={props.t('settings.tagEnNamePlaceholder')}
                    disabled={props.loading}
                  />
                </div>
                <div class="space-y-2">
                  <Label for="enIntro">{props.t('settings.tagEnIntro')}</Label>
                  <Textarea
                    id="enIntro"
                    value={props.form.enIntro}
                    onChange={(e: any) => props.setForm({ ...props.form, enIntro: e.target.value })}
                    placeholder={props.t('settings.tagEnIntroPlaceholder')}
                    disabled={props.loading}
                    rows={3}
                  />
                </div>
              </TabsContent>
            </Tabs>

            <div class="space-y-2">
              <Label for="links">{props.t('settings.tagExternalLinks')}</Label>
              <Input
                id="links"
                value={props.form.links}
                onChange={(e: any) => props.setForm({ ...props.form, links: e.target.value })}
                placeholder={props.t('settings.tagExternalLinksPlaceholder')}
                disabled={props.loading}
              />
            </div>
          </DialogBody>
          <DialogFooter>
            <Button
              variant="outline"
              onClick={handleClose}
              disabled={props.loading}
            >
              {props.t('common.cancel')}
            </Button>
            <Button
              onClick={handleSubmit}
              disabled={props.loading || !isFormValid()}
            >
              {props.mode === 'create'
                ? (props.loading ? props.t('settings.tagCreating') : props.t('settings.tagCreate'))
                : (props.loading ? props.t('settings.tagSaving') : props.t('settings.tagSaveChanges'))}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </>
  );
}
