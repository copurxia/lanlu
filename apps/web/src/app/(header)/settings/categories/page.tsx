import { createMemo, createSignal, createTrackedEffect, For, Show } from 'solid-js';
import { Card, CardContent, CardDescription } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Badge } from '@/components/ui/badge';
import { Textarea } from '@/components/ui/textarea';
import { Switch } from '@/components/ui/switch';
import { Dialog, DialogBody, DialogContent, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select';
import { Plus, Search, Edit2, Trash2, Play, FolderOpen, ChevronUp, ChevronDown } from '@lucide/solid';
import { useAuth } from '@/contexts/AuthContext';
import { useLanguage } from '@/contexts/LanguageContext';
import { CategoryService, type Category, type CategoryCreateRequest, type CategoryUpdateRequest } from '@/lib/services/category-service';
import { PluginService, type Plugin } from '@/lib/services/plugin-service';
import { useToast } from '@/hooks/use-toast';
import { useConfirmContext } from '@/contexts/ConfirmProvider';
import { Checkbox } from '@/components/ui/checkbox';
import { extractApiError } from '@/lib/utils/api-utils';

export default function CategoriesSettingsPage() {
  const { t } = useLanguage();
  const auth = useAuth();
  const { success, error: showError } = useToast();
  const { confirm } = useConfirmContext();

  const [loading, setLoading] = createSignal(false);

  // Categories list
  const [categories, setCategories] = createSignal<Category[]>([]);
  const [categoriesLoading, setCategoriesLoading] = createSignal(false);

  // Filters
  const [searchQuery, setSearchQuery] = createSignal('');
  const [enabledFilter, setEnabledFilter] = createSignal<string>('all');

  // Create form
  const [createForm, setCreateForm] = createSignal<CategoryCreateRequest>({
    name: '',
    scan_path: '',
    description: '',
    sort_order: 0,
    enabled: true,
    plugins: [],
  });

  // Create dialog
  const [createDialogOpen, setCreateDialogOpen] = createSignal(false);

  // Edit dialog
  const [editDialogOpen, setEditDialogOpen] = createSignal(false);
  const [editingCategory, setEditingCategory] = createSignal<Category | null>(null);
  const [editForm, setEditForm] = createSignal<CategoryUpdateRequest>({});

  // Metadata plugins
  const [metadataPlugins, setMetadataPlugins] = createSignal<Plugin[]>([]);

  // Check if current user is admin
  const isAdmin = createMemo(() => {
    return auth.isAuthenticated && auth.user?.isAdmin === true;
  });

  const getErrorMessage = (error: unknown, fallback: string) => extractApiError(error, fallback);

  // Load categories
  const loadCategories = async (isCancelled?: () => boolean) => {
    if (!auth.isAuthenticated) return;
    setCategoriesLoading(true);
    try {
      const cats = await CategoryService.getAllCategoriesAdmin();
      if (isCancelled?.()) return;
      // Apply filters
      let filtered = cats;
      const currentQuery = searchQuery();
      if (currentQuery) {
        const query = currentQuery.toLowerCase();
        filtered = filtered.filter(cat =>
          cat.name.toLowerCase().includes(query) ||
          cat.description.toLowerCase().includes(query) ||
          cat.scan_path.toLowerCase().includes(query)
        );
      }
      const currentEnabledFilter = enabledFilter();
      if (currentEnabledFilter !== 'all') {
        filtered = filtered.filter(cat => cat.enabled === (currentEnabledFilter === 'enabled'));
      }
      setCategories(filtered);
    } catch (e) {
      if (!isCancelled?.()) showError(getErrorMessage(e, t('settings.categoryLoadFailed')));
    } finally {
      if (!isCancelled?.()) setCategoriesLoading(false);
    }
  };

  createTrackedEffect(() => {
    if (!auth.isAuthenticated) return;
    searchQuery();
    enabledFilter();
    let cancelled = false;
    void loadCategories(() => cancelled);
    return () => {
      cancelled = true;
    };
  });

  // Load metadata plugins
  createTrackedEffect(() => {
    if (!auth.isAuthenticated) return;
    let cancelled = false;
    const loadMetadataPlugins = async () => {
      try {
        const plugins = await PluginService.getMetadataPlugins();
        if (!cancelled) setMetadataPlugins(plugins);
      } catch (e) {
        console.error('Failed to load metadata plugins:', e);
      }
    };
    void loadMetadataPlugins();
    return () => {
      cancelled = true;
    };
  });

  const metadataPluginMap = createMemo(() => {
    return new Map(metadataPlugins().map((plugin) => [plugin.namespace, plugin]));
  });

  const togglePlugin = (current: string[] | undefined, namespace: string, checked: boolean): string[] => {
    const selected = current || [];
    if (checked) {
      return selected.includes(namespace) ? selected : [...selected, namespace];
    }
    return selected.filter((item) => item !== namespace);
  };

  const getOrderedPluginNamespaces = (current: string[] | undefined): string[] => {
    const selected = (current || []).filter((item) => item.trim().length > 0);
    const selectedSet = new Set(selected);
    const unselected = metadataPlugins()
      .map((plugin) => plugin.namespace)
      .filter((namespace) => !selectedSet.has(namespace));
    return [...selected, ...unselected];
  };

  const movePlugin = (current: string[] | undefined, namespace: string, direction: -1 | 1): string[] => {
    const selected = [...(current || [])];
    const index = selected.indexOf(namespace);
    const target = index + direction;
    if (index < 0 || target < 0 || index >= selected.length || target >= selected.length) {
      return selected;
    }
    const temp = selected[index];
    selected[index] = selected[target];
    selected[target] = temp;
    return selected;
  };

  const handleCreateCategory = async () => {
    const form = createForm();
    if (!form.name.trim() || !form.scan_path.trim()) {
      showError(t('settings.categoryNamePathRequired'));
      return;
    }

    setLoading(true);

    try {
      const result = await CategoryService.createCategory(form);
      if (!result.success) {
        showError(result.error || t('settings.categoryCreateFailed'));
        return;
      }
      setCreateForm({
        name: '',
        scan_path: '',
        description: '',
        sort_order: 0,
        enabled: true,
      });
      setCreateDialogOpen(false);
      await loadCategories();
      success(t('settings.categoryCreatedSuccess'));
    } catch (e) {
      showError(getErrorMessage(e, t('settings.categoryCreateFailed')));
    } finally {
      setLoading(false);
    }
  };

  const handleEditCategory = (category: Category) => {
    setEditingCategory(category);
    setEditForm({
      name: category.name,
      scan_path: category.scan_path,
      description: category.description,
      sort_order: category.sort_order,
      enabled: category.enabled,
      plugins: category.plugins || [],
    });
    setEditDialogOpen(true);
  };

  const handleUpdateCategory = async () => {
    const editing = editingCategory();
    if (!editing) return;
    const form = editForm();
    if (!form.name?.trim() || !form.scan_path?.trim()) {
      showError(t('settings.categoryNamePathRequired'));
      return;
    }

    setLoading(true);

    try {
      const result = await CategoryService.updateCategory(editing.catid, form);
      if (!result.success) {
        showError(result.error || t('settings.categoryUpdateFailed'));
        return;
      }
      setEditDialogOpen(false);
      setEditingCategory(null);
      await loadCategories();
      success(t('settings.categoryUpdatedSuccess'));
    } catch (e) {
      showError(getErrorMessage(e, t('settings.categoryUpdateFailed')));
    } finally {
      setLoading(false);
    }
  };

  const handleDeleteCategory = async (catid: string) => {
    const confirmed = await confirm({
      title: t('settings.categoryDeleteConfirmTitle'),
      description: t('settings.categoryDeleteConfirm'),
      confirmText: t('common.delete'),
      cancelText: t('common.cancel'),
      variant: 'destructive',
    });

    if (!confirmed) return;

    setLoading(true);
    try {
      const result = await CategoryService.deleteCategory(catid);
      if (result.success) {
        await loadCategories();
        success(t('settings.categoryDeletedSuccess'));
      } else {
        showError(result.error || t('settings.categoryDeleteFailed'));
      }
    } catch (e) {
      showError(getErrorMessage(e, t('settings.categoryDeleteFailed')));
    } finally {
      setLoading(false);
    }
  };

  const handleToggleEnabled = async (catid: string, enabled: boolean) => {
    try {
      await CategoryService.updateCategory(catid, { enabled });
      await loadCategories();
    } catch (e) {
      showError(getErrorMessage(e, t('settings.categoryUpdateFailed')));
    }
  };

  const handleScanCategory = async (catid: string) => {
    setLoading(true);
    try {
      const result = await CategoryService.scanCategory(catid);
      if (result.success) {
        success(t('settings.categoryScanStarted'));
      } else {
        showError(result.error || t('settings.categoryScanFailed'));
      }
    } catch (e) {
      showError(getErrorMessage(e, t('settings.categoryScanFailed')));
    } finally {
      setLoading(false);
    }
  };

  const handleScanMediaLibrary = async () => {
    setLoading(true);
    try {
      const result = await CategoryService.scanMediaLibrary();
      if (result.success) {
        success(t('settings.categoryScanAllStarted'));
      } else {
        showError(result.error || t('settings.categoryScanAllFailed'));
      }
    } catch (e) {
      showError(getErrorMessage(e, t('settings.categoryScanAllFailed')));
    } finally {
      setLoading(false);
    }
  };

  const loginFallback = (
    <div class="space-y-6">
      <div class="flex items-center justify-between">
        <div class="space-y-1">
          <h2 class="text-xl font-semibold flex items-center gap-2">
            <FolderOpen class="w-5 h-5" />
            {t('settings.categories')}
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
            <FolderOpen class="w-5 h-5" />
            {t('settings.categories')}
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
          <div class="flex items-center justify-between">
            <div class="space-y-1">
              <h2 class="text-xl font-semibold flex items-center gap-2">
                <FolderOpen class="w-5 h-5" />
                {t('settings.categories')}
              </h2>
              <p class="text-sm text-muted-foreground">{t('settings.categoriesDescription')}</p>
            </div>
          </div>

          <div class="flex flex-col gap-2 sm:flex-row sm:items-center">
            <div class="relative flex-1 min-w-0">
              <Search class="absolute left-2 top-2.5 h-4 w-4 text-muted-foreground" />
              <Input
                placeholder={t('settings.categorySearchPlaceholder')}
                value={searchQuery()}
                onChange={(e: any) => setSearchQuery(e.target.value)}
                class="pl-8"
              />
            </div>

            {/* Keep the search field readable on mobile by collapsing actions into icons. */}
            <div class="flex gap-2">
              <Select value={enabledFilter()} onValueChange={setEnabledFilter}>
                <SelectTrigger class="flex-1 min-w-0 sm:flex-none sm:w-[180px]">
                  <SelectValue placeholder={t('settings.categoryAllStatuses')} />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="all">{t('settings.categoryAllStatuses')}</SelectItem>
                  <SelectItem value="enabled">{t('settings.categoryEnabled')}</SelectItem>
                  <SelectItem value="disabled">{t('settings.categoryDisabled')}</SelectItem>
                </SelectContent>
              </Select>

              {/* Mobile: icon-only media library scan */}
              <Button
                type="button"
                variant="outline"
                size="icon"
                class="sm:hidden"
                aria-label={t('settings.categoryScanMediaLibrary')}
                title={t('settings.categoryScanMediaLibrary')}
                onClick={handleScanMediaLibrary}
                disabled={loading()}
              >
                <Play class="h-4 w-4" />
              </Button>
              {/* Desktop: media library scan */}
              <Button
                type="button"
                variant="outline"
                class="hidden sm:inline-flex items-center gap-2"
                onClick={handleScanMediaLibrary}
                disabled={loading()}
              >
                <Play class="h-4 w-4" />
                {t('settings.categoryScanMediaLibrary')}
              </Button>

              {/* Mobile: icon-only create */}
              <Button
                type="button"
                size="icon"
                class="sm:hidden"
                aria-label={t('settings.categoryCreate')}
                title={t('settings.categoryCreate')}
                onClick={() => setCreateDialogOpen(true)}
              >
                <Plus class="h-4 w-4" />
              </Button>
              {/* Desktop: normal create */}
              <Button
                type="button"
                class="hidden sm:inline-flex items-center gap-2"
                onClick={() => setCreateDialogOpen(true)}
              >
                <Plus class="h-4 w-4" />
                {t('settings.categoryCreate')}
              </Button>
            </div>
          </div>

          {categoriesLoading() ? (
            <p class="text-sm text-muted-foreground">{t('common.loading')}</p>
          ) : categories().length === 0 ? (
            <p class="text-sm text-muted-foreground">{t('settings.categoryNoCategories')}</p>
          ) : (
            <div class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-4">
              <For each={categories()}>
                {(category) => (
                  <Card class="overflow-hidden hover:shadow-md transition-shadow">
                    {/* Cover */}
                    <div class="relative aspect-3/1">
                      {category.cover_asset_id ? (
                        <div
                          class="absolute inset-0 bg-center bg-no-repeat bg-contain sm:bg-cover"
                          style={{ 'background-image': `url(/api/assets/${category.cover_asset_id})` }}
                        />
                      ) : (
                        <div class="absolute inset-0 bg-linear-to-br from-muted/40 via-muted/20 to-background" />
                      )}
                      {/* Only add a veil for the placeholder; generated covers are already composed for readability. */}
                      {!category.cover_asset_id ? <div class="absolute inset-0 bg-background/50" /> : null}

                      {/* Mosaic is embedded into the generated cover image (SVG). */}
                    </div>

                    <CardContent class="space-y-3 pt-4">
                      {/* Reduced external metadata per fig3: keep name/description; hide scan_path + sort_order */}
                      <div class="flex items-center justify-between gap-3">
                        <div class="flex items-center gap-2 min-w-0">
                          <div class="text-lg font-semibold leading-tight truncate">{category.name}</div>
                          <Badge variant="outline" class="text-xs shrink-0">
                            {category.archive_count} {t('settings.categoryArchives')}
                          </Badge>
                        </div>
                        <Switch
                          checked={category.enabled}
                          onCheckedChange={(checked: boolean) => handleToggleEnabled(category.catid, checked)}
                          disabled={loading()}
                          aria-label={category.name}
                        />
                      </div>
                      <CardDescription class="line-clamp-2">
                        {category.description || t('settings.categoryNoDescription')}
                      </CardDescription>

                      <div class="flex items-center gap-2 pt-1">
                        <Button
                          variant="outline"
                          size="sm"
                          onClick={() => handleScanCategory(category.catid)}
                          disabled={loading() || !category.enabled}
                          title={t('settings.categoryScanTooltip')}
                          class="flex-1"
                        >
                          <Play class="w-4 h-4 mr-1" />
                          {t('settings.categoryScan')}
                        </Button>
                        <Button
                          variant="outline"
                          size="sm"
                          onClick={() => handleEditCategory(category)}
                          disabled={loading()}
                          aria-label={t('common.edit')}
                          title={t('common.edit')}
                        >
                          <Edit2 class="w-4 h-4" />
                        </Button>
                        <Button
                          variant="destructive"
                          size="sm"
                          onClick={() => handleDeleteCategory(category.catid)}
                          disabled={loading()}
                          aria-label={t('common.delete')}
                          title={t('common.delete')}
                        >
                          <Trash2 class="w-4 h-4" />
                        </Button>
                      </div>
                    </CardContent>
                  </Card>
                )}
              </For>
            </div>
          )}

          {/* Create Dialog */}
          <Dialog open={createDialogOpen()} onOpenChange={(open) => {
            setCreateDialogOpen(open);
            if (!open) {
              setCreateForm({
                name: '',
                scan_path: '',
                description: '',
                sort_order: 0,
                enabled: true,
                plugins: [],
              });
            }
          }}>
            <DialogContent size="lg">
              <DialogHeader>
                <DialogTitle>{t('settings.createNewCategory')}</DialogTitle>
              </DialogHeader>
              <DialogBody class="space-y-4">
                <div class="grid gap-3 sm:grid-cols-2">
                  <div class="space-y-2">
                    <Label for="create-name">{t('settings.categoryName')} *</Label>
                    <Input
                      id="create-name"
                      value={createForm().name}
                      onChange={(e: any) => setCreateForm({ ...createForm(), name: e.target.value })}
                      placeholder={t('settings.categoryNamePlaceholder')}
                      disabled={loading()}
                    />
                  </div>
                  <div class="space-y-2">
                    <Label for="create-scan-path">{t('settings.categoryScanPath')} *</Label>
                    <Input
                      id="create-scan-path"
                      value={createForm().scan_path}
                      onChange={(e: any) => setCreateForm({ ...createForm(), scan_path: e.target.value })}
                      placeholder={t('settings.categoryScanPathPlaceholder')}
                      disabled={loading()}
                    />
                  </div>
                </div>
                <div class="space-y-2">
                  <Label for="create-description">{t('settings.categoryDescription')}</Label>
                  <Textarea
                    id="create-description"
                    value={createForm().description}
                    onChange={(e: any) => setCreateForm({ ...createForm(), description: e.target.value })}
                    placeholder={t('settings.categoryDescriptionPlaceholder')}
                    disabled={loading()}
                    rows={2}
                  />
                </div>
                <div class="grid gap-3 sm:grid-cols-[minmax(0,1fr)_auto] sm:items-end">
                  <div class="space-y-2 min-w-0">
                    <Label for="create-sort-order">{t('settings.categorySortOrder')}</Label>
                    <Input
                      id="create-sort-order"
                      type="number"
                      value={createForm().sort_order}
                      onChange={(e: any) => setCreateForm({ ...createForm(), sort_order: parseInt(e.target.value) || 0 })}
                      placeholder="0"
                      disabled={loading()}
                    />
                  </div>
                  <div class="flex items-center space-x-2 sm:self-center">
                    <Switch
                      id="create-enabled"
                      checked={createForm().enabled}
                      onCheckedChange={(checked: boolean) => setCreateForm({ ...createForm(), enabled: checked })}
                      disabled={loading()}
                    />
                    <Label for="create-enabled">{t('settings.categoryEnabled')}</Label>
                  </div>
                </div>
                {metadataPlugins().length > 0 && (
                  <div class="space-y-2">
                    <Label>{t('settings.categoryPlugins')}</Label>
                    <p class="text-xs text-muted-foreground mb-2">
                      {t('settings.categoryPluginsDescription')}
                    </p>
                    <p class="text-xs text-muted-foreground">{t("settings.categoryPluginsOrderHint")}</p>
                    <div class="space-y-1">
                      <For each={getOrderedPluginNamespaces(createForm().plugins)}>
                        {(namespace) => {
                          const selected = () => createForm().plugins || [];
                          const selectedIndex = () => selected().indexOf(namespace);
                          const checked = () => selectedIndex() >= 0;
                          const plugin = () => metadataPluginMap().get(namespace);
                          return (
                            <div class="flex items-center justify-between rounded-md border px-2 py-1">
                              <div class="flex items-center gap-2 min-w-0">
                                <Checkbox
                                  id={"create-plugin-" + namespace}
                                  checked={checked()}
                                  onCheckedChange={(nextChecked: boolean) => {
                                    setCreateForm(prev => ({
                                      ...prev,
                                      plugins: togglePlugin(prev.plugins, namespace, !!nextChecked),
                                    }));
                                  }}
                                  disabled={loading()}
                                />
                                <Label for={"create-plugin-" + namespace} class="text-sm cursor-pointer truncate">
                                  {checked() ? (selectedIndex() + 1) + ". " : ""}{plugin()?.name || namespace}
                                </Label>
                              </div>
                              <div class="flex items-center gap-1">
                                <Button
                                  type="button"
                                  size="icon"
                                  variant="ghost"
                                  class="h-7 w-7"
                                  aria-label={t("settings.categoryPluginMoveUp")}
                                  onClick={() => setCreateForm(prev => ({ ...prev, plugins: movePlugin(prev.plugins, namespace, -1) }))}
                                  disabled={loading() || !checked() || selectedIndex() <= 0}
                                >
                                  <ChevronUp class="h-4 w-4" />
                                </Button>
                                <Button
                                  type="button"
                                  size="icon"
                                  variant="ghost"
                                  class="h-7 w-7"
                                  aria-label={t("settings.categoryPluginMoveDown")}
                                  onClick={() => setCreateForm(prev => ({ ...prev, plugins: movePlugin(prev.plugins, namespace, 1) }))}
                                  disabled={loading() || !checked() || selectedIndex() === selected().length - 1}
                                >
                                  <ChevronDown class="h-4 w-4" />
                                </Button>
                              </div>
                            </div>
                          );
                        }}
                      </For>
                    </div>
                  </div>
                )}
              </DialogBody>
              <DialogFooter>
                <Button
                  variant="outline"
                  onClick={() => setCreateDialogOpen(false)}
                  disabled={loading()}
                >
                  {t('common.cancel')}
                </Button>
                <Button
                  onClick={handleCreateCategory}
                  disabled={loading() || !createForm().name.trim() || !createForm().scan_path.trim()}
                >
                  {loading() ? t('settings.categoryCreating') : t('settings.categoryCreate')}
                </Button>
              </DialogFooter>
            </DialogContent>
          </Dialog>

          {/* Edit Dialog */}
          <Dialog open={editDialogOpen()} onOpenChange={(open) => {
            setEditDialogOpen(open);
            if (!open) {
              setEditingCategory(null);
              setEditForm({});
            }
          }}>
            <DialogContent size="lg">
              <DialogBody class="space-y-4">
                <div class="grid gap-3 sm:grid-cols-2">
                  <div class="space-y-2">
                    <Label for="edit-name">{t('settings.categoryName')} *</Label>
                    <Input
                      id="edit-name"
                      value={editForm().name || ''}
                      onChange={(e: any) => setEditForm({ ...editForm(), name: e.target.value })}
                      placeholder={t('settings.categoryNamePlaceholder')}
                      disabled={loading()}
                    />
                  </div>
                  <div class="space-y-2">
                    <Label for="edit-scan-path">{t('settings.categoryScanPath')} *</Label>
                    <Input
                      id="edit-scan-path"
                      value={editForm().scan_path || ''}
                      onChange={(e: any) => setEditForm({ ...editForm(), scan_path: e.target.value })}
                      placeholder={t('settings.categoryScanPathPlaceholder')}
                      disabled={loading()}
                    />
                  </div>
                </div>
                <div class="space-y-2">
                  <Label for="edit-description">{t('settings.categoryDescription')}</Label>
                  <Textarea
                    id="edit-description"
                    value={editForm().description || ''}
                    onChange={(e: any) => setEditForm({ ...editForm(), description: e.target.value })}
                    placeholder={t('settings.categoryDescriptionPlaceholder')}
                    disabled={loading()}
                    rows={2}
                  />
                </div>
                <div class="space-y-2">
                  <Label for="edit-sort-order">{t('settings.categorySortOrder')}</Label>
                  <Input
                    id="edit-sort-order"
                    type="number"
                    value={editForm().sort_order || 0}
                    onChange={(e: any) => setEditForm({ ...editForm(), sort_order: parseInt(e.target.value) || 0 })}
                    placeholder="0"
                    disabled={loading()}
                  />
                </div>
                {metadataPlugins().length > 0 && (
                  <div class="space-y-2">
                    <Label>{t('settings.categoryPlugins')}</Label>
                    <p class="text-xs text-muted-foreground mb-2">
                      {t('settings.categoryPluginsDescription')}
                    </p>
                    <p class="text-xs text-muted-foreground">{t("settings.categoryPluginsOrderHint")}</p>
                    <div class="space-y-1">
                      <For each={getOrderedPluginNamespaces(editForm().plugins)}>
                        {(namespace) => {
                          const selected = () => editForm().plugins || [];
                          const selectedIndex = () => selected().indexOf(namespace);
                          const checked = () => selectedIndex() >= 0;
                          const plugin = () => metadataPluginMap().get(namespace);
                          return (
                            <div class="flex items-center justify-between rounded-md border px-2 py-1">
                              <div class="flex items-center gap-2 min-w-0">
                                <Checkbox
                                  id={"edit-plugin-" + namespace}
                                  checked={checked()}
                                  onCheckedChange={(nextChecked: boolean) => {
                                    setEditForm(prev => ({
                                      ...prev,
                                      plugins: togglePlugin(prev.plugins, namespace, !!nextChecked),
                                    }));
                                  }}
                                  disabled={loading()}
                                />
                                <Label for={"edit-plugin-" + namespace} class="text-sm cursor-pointer truncate">
                                  {checked() ? (selectedIndex() + 1) + ". " : ""}{plugin()?.name || namespace}
                                </Label>
                              </div>
                              <div class="flex items-center gap-1">
                                <Button
                                  type="button"
                                  size="icon"
                                  variant="ghost"
                                  class="h-7 w-7"
                                  aria-label={t("settings.categoryPluginMoveUp")}
                                  onClick={() => setEditForm(prev => ({ ...prev, plugins: movePlugin(prev.plugins, namespace, -1) }))}
                                  disabled={loading() || !checked() || selectedIndex() <= 0}
                                >
                                  <ChevronUp class="h-4 w-4" />
                                </Button>
                                <Button
                                  type="button"
                                  size="icon"
                                  variant="ghost"
                                  class="h-7 w-7"
                                  aria-label={t("settings.categoryPluginMoveDown")}
                                  onClick={() => setEditForm(prev => ({ ...prev, plugins: movePlugin(prev.plugins, namespace, 1) }))}
                                  disabled={loading() || !checked() || selectedIndex() === selected().length - 1}
                                >
                                  <ChevronDown class="h-4 w-4" />
                                </Button>
                              </div>
                            </div>
                          );
                        }}
                      </For>
                    </div>
                  </div>
                )}
              </DialogBody>
              <DialogFooter>
                <Button
                  variant="outline"
                  onClick={() => setEditDialogOpen(false)}
                  disabled={loading()}
                >
                  {t('common.cancel')}
                </Button>
                <Button
                  onClick={handleUpdateCategory}
                  disabled={loading() || !editForm().name?.trim() || !editForm().scan_path?.trim()}
                >
                  {loading() ? t('settings.categorySaving') : t('settings.categorySaveChanges')}
                </Button>
              </DialogFooter>
            </DialogContent>
          </Dialog>
        </div>
      </Show>
    </Show>
  );
}
