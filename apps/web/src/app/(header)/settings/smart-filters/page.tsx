import { createSignal, createTrackedEffect, createUniqueId, For } from 'solid-js';
import { Dynamic } from '@solidjs/web';
import { logger } from '@/lib/utils/logger';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Switch } from '@/components/ui/switch';
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select';
import { Dialog, DialogBody, DialogContent, DialogFooter } from '@/components/ui/dialog';
import { Filter, Plus, Pencil, Trash2, GripVertical, ChevronUp, ChevronDown } from '@lucide/solid';
import { useLanguage } from '@/contexts/LanguageContext';
import { useAuth } from '@/contexts/AuthContext';
import { apiClient } from '@/lib/api';
import { useToast } from '@/hooks/use-toast';
import { useConfirmContext } from '@/contexts/ConfirmProvider';
import { ICON_OPTIONS, SORT_BY_OPTIONS, getIconByValue } from '@/lib/utils/constants';

interface SmartFilter {
  id: number;
  name: string;
  translations: Record<string, { text?: string; intro?: string }>;
  icon: string;
  query: string;
  sort_by: string;
  sort_order: string;
  date_from: string;
  date_to: string;
  newonly: boolean;
  untaggedonly: boolean;
  sort_order_num: number;
  enabled: boolean;
}

export default function SmartFiltersPage() {
  const fieldId = createUniqueId();
  const lang = useLanguage();
  const t = lang.t;
  const auth = useAuth();
  const { success } = useToast();
  const { confirm } = useConfirmContext();
  const [filters, setFilters] = createSignal<SmartFilter[]>([]);
  const [loading, setLoading] = createSignal(true);
  const [dialogOpen, setDialogOpen] = createSignal(false);
  const [editingFilter, setEditingFilter] = createSignal<SmartFilter | null>(null);

  // Drag state
  const [dragIndex, setDragIndex] = createSignal<number | null>(null);
  const [dropIndex, setDropIndex] = createSignal<number | null>(null);
  let draggedItem: SmartFilter | null = null;

  const [formData, setFormData] = createSignal<Partial<SmartFilter>>({
    name: '',
    translations: {},
    icon: 'Filter',
    query: '',
    sort_by: '',
    sort_order: 'desc',
    date_from: '',
    date_to: '',
    newonly: false,
    untaggedonly: false,
    enabled: true,
  });

  const loadFilters = async () => {
    if (!auth.isAuthenticated) {
      setFilters([]);
      setLoading(false);
      return;
    }
    try {
      setLoading(true);
      const response = await apiClient.get('/api/admin/smart_filters');
      setFilters(response.data.data?.items || []);
    } catch (error) {
      logger.apiError('load smart filters', error);
    } finally {
      setLoading(false);
    }
  };

  createTrackedEffect(() => {
    void loadFilters();
  });

  const handleCreate = () => {
    setEditingFilter(null);
    setFormData({
      name: '',
      translations: {},
      icon: 'Filter',
      query: '',
      sort_by: '_default',
      sort_order: 'desc',
      date_from: '',
      date_to: '',
      newonly: false,
      untaggedonly: false,
      enabled: true,
    });
    setDialogOpen(true);
  };

  const handleEdit = (filter: SmartFilter) => {
    setEditingFilter(filter);
    setFormData({
      name: filter.name,
      translations: filter.translations || {},
      icon: filter.icon || 'Filter',
      query: filter.query,
      sort_by: filter.sort_by || '_default',
      sort_order: filter.sort_order || 'desc',
      date_from: filter.date_from,
      date_to: filter.date_to,
      newonly: filter.newonly,
      untaggedonly: filter.untaggedonly,
      enabled: filter.enabled,
    });
    setDialogOpen(true);
  };

  const handleSave = async () => {
    try {
      // Convert _default back to empty string for API
      const dataToSave = {
        ...formData(),
        sort_by: formData().sort_by === '_default' ? '' : formData().sort_by,
      };
      const editing = editingFilter();
      if (editing) {
        await apiClient.put(`/api/admin/smart_filters/${editing.id}`, dataToSave);
      } else {
        await apiClient.post('/api/admin/smart_filters', dataToSave);
      }
      setDialogOpen(false);
      loadFilters();
    } catch (error) {
      logger.operationFailed('save smart filter', error);
    }
  };

  const handleDelete = async (id: number) => {
    const confirmed = await confirm({
      title: t('settings.smartFilterDeleteConfirmTitle'),
      description: t('settings.smartFilterDeleteConfirm'),
      confirmText: t('common.delete'),
      cancelText: t('common.cancel'),
      variant: 'destructive',
    });

    if (!confirmed) return;

    try {
      await apiClient.delete(`/api/admin/smart_filters/${id}`);
      loadFilters();
      success(t('settings.smartFilterDeletedSuccess'));
    } catch (error) {
      logger.operationFailed('delete smart filter', error);
    }
  };

  const handleToggle = async (id: number) => {
    try {
      await apiClient.post(`/api/admin/smart_filters/${id}/toggle`);
      loadFilters();
    } catch (error) {
      logger.operationFailed('toggle smart filter', error);
    }
  };

  // Drag and drop handlers
  const handleDragStart = (e: DragEvent, index: number) => {
    draggedItem = filters()[index];
    setDragIndex(index);
    if (e.dataTransfer) {
      e.dataTransfer.effectAllowed = 'move';
      e.dataTransfer.setData('text/plain', index.toString());
    }
  };

  const handleDragOver = (e: DragEvent, index: number) => {
    e.preventDefault();
    if (e.dataTransfer) e.dataTransfer.dropEffect = 'move';
    if (dragIndex() !== null && index !== dragIndex()) {
      setDropIndex(index);
    }
  };

  const handleDragLeave = () => {
    setDropIndex(null);
  };

  const handleDrop = async (e: DragEvent, targetIndex: number) => {
    e.preventDefault();

    const currentDragIndex = dragIndex();
    if (currentDragIndex === null || currentDragIndex === targetIndex) {
      setDragIndex(null);
      setDropIndex(null);
      return;
    }

    // Reorder the filters array
    const newFilters = [...filters()];
    const [movedItem] = newFilters.splice(currentDragIndex, 1);
    newFilters.splice(targetIndex, 0, movedItem);

    // Update local state immediately for responsive UI
    setFilters(newFilters);
    setDragIndex(null);
    setDropIndex(null);

    // Save new order to backend
    await saveSortOrder(newFilters);
  };

  const handleDragEnd = () => {
    setDragIndex(null);
    setDropIndex(null);
    draggedItem = null;
  };

  const handleMoveUp = async (index: number) => {
    if (index === 0) return;
    const newFilters = [...filters()];
    [newFilters[index - 1], newFilters[index]] = [newFilters[index], newFilters[index - 1]];
    setFilters(newFilters);
    await saveSortOrder(newFilters);
  };

  const handleMoveDown = async (index: number) => {
    const currentFilters = filters();
    if (index >= currentFilters.length - 1) return;
    const newFilters = [...currentFilters];
    [newFilters[index], newFilters[index + 1]] = [newFilters[index + 1], newFilters[index]];
    setFilters(newFilters);
    await saveSortOrder(newFilters);
  };

  const saveSortOrder = async (updatedFilters: SmartFilter[]) => {
    try {
      const orders = updatedFilters.map((filter, idx) => ({
        id: filter.id,
        sort_order_num: idx,
      }));

      await apiClient.post('/api/admin/smart_filters/reorder', { orders });
    } catch (error) {
      logger.operationFailed('save sort order', error);
      loadFilters(); // Reload on error
    }
  };

  const getIconComponent = (iconName: string) => {
    const IconComponent = getIconByValue(iconName);
    return <Dynamic component={IconComponent} class="h-4 w-4" />;
  };

  const getSortByLabel = (sortBy: string) => {
    if (!sortBy) return t('settings.smartFilterDefault');
    switch (sortBy) {
      case 'date_added':
      case 'created_at': return t('home.createdAt');
      case 'release_at': return t('home.releaseAt');
      case 'updated_at': return t('home.updatedAt');
      case 'lastread': return t('home.lastRead');
      case 'title': return t('home.titleSort');
      case 'pagecount': return t('home.pageCount');
      default: return sortBy;
    }
  };

  const getSortOrderLabel = (sortOrder: string) => {
    switch (sortOrder) {
      case 'asc': return t('common.asc');
      case 'desc': return t('common.desc');
      default: return t('common.desc');
    }
  };

  return (
    <div class="space-y-6">
      <div class="flex items-center justify-between">
        <div class="space-y-1">
          <h2 class="text-xl font-semibold flex items-center gap-2">
            <Filter class="w-5 h-5" />
            {t('settings.smartFilters')}
          </h2>
          <p class="text-sm text-muted-foreground">{t('settings.smartFiltersDescription')}</p>
        </div>
        <Button onClick={handleCreate}>
          <Plus class="w-4 h-4 mr-2" />
          {t('common.add')}
        </Button>
      </div>

      <div class="space-y-4">
        {loading() ? (
          <div class="text-center py-8 text-muted-foreground">{t('common.loading')}</div>
        ) : filters().length === 0 ? (
          <div class="text-center py-8 text-muted-foreground">{t('common.noData')}</div>
        ) : (
          <div class="space-y-2">
            <For each={filters()}>
              {(filter, index) => (
                <div
                  draggable="true"
                  onDragStart={(e) => handleDragStart(e, index())}
                  onDragOver={(e) => handleDragOver(e, index())}
                  onDragLeave={handleDragLeave}
                  onDrop={(e) => handleDrop(e, index())}
                  onDragEnd={handleDragEnd}
                  class={`p-3 border rounded-lg transition-all
                    ${dragIndex() === index() ? 'opacity-50 scale-[0.98]' : ''}
                    ${dropIndex() === index() ? 'border-primary border-2 bg-primary/5' : 'hover:bg-muted/50'}
                    cursor-grab active:cursor-grabbing
                  `}
                >
                  {/* Mobile layout (multi-line details to avoid information loss). */}
                  <div class="flex flex-col gap-3 sm:hidden">
                    <div class="flex w-full items-center gap-3 min-w-0">
                      <div class="flex items-center text-muted-foreground shrink-0">
                        <GripVertical class="h-5 w-5" />
                      </div>

                      <div class="flex items-center gap-2 min-w-0 flex-1">
                        {getIconComponent(filter.icon)}
                        <span class="font-medium truncate">
                          {lang.language !== 'zh' && filter.translations?.[lang.language]?.text ? filter.translations[lang.language].text : filter.name}
                        </span>
                      </div>

                      <div class="flex items-center gap-2 shrink-0">
                        {index() === 0 && filters().length > 1 && (
                          <Button
                            variant="ghost"
                            size="icon"
                            onClick={() => handleMoveDown(index())}
                            class="h-8 w-8"
                            aria-label={t('common.moveDown')}
                            title={t('common.moveDown')}
                          >
                            <ChevronDown class="h-4 w-4" />
                          </Button>
                        )}
                        {index() > 0 && (
                          <Button
                            variant="ghost"
                            size="icon"
                            onClick={() => handleMoveUp(index())}
                            class="h-8 w-8"
                            aria-label={t('common.moveUp')}
                            title={t('common.moveUp')}
                          >
                            <ChevronUp class="h-4 w-4" />
                          </Button>
                        )}
                        <Switch
                          checked={filter.enabled}
                          onCheckedChange={() => handleToggle(filter.id)}
                          aria-label={filter.name}
                        />
                        <Button
                          variant="ghost"
                          size="icon"
                          onClick={() => handleEdit(filter)}
                          aria-label={t('common.edit')}
                          title={t('common.edit')}
                        >
                          <Pencil class="h-4 w-4" />
                        </Button>
                        <Button
                          variant="ghost"
                          size="icon"
                          onClick={() => handleDelete(filter.id)}
                          aria-label={t('common.delete')}
                          title={t('common.delete')}
                        >
                          <Trash2 class="h-4 w-4 text-destructive" />
                        </Button>
                      </div>
                    </div>

                    <div class="w-full text-xs text-muted-foreground leading-relaxed wrap-break-word">
                      <div class="flex flex-wrap gap-x-2 gap-y-1">
                        {filter.query && <span>Q: {filter.query}</span>}
                        {filter.newonly && <span class="text-blue-500">{t('search.newOnly')}</span>}
                        {filter.untaggedonly && <span class="text-orange-500">{t('search.untaggedOnly')}</span>}
                        {filter.date_from && <span>{t('settings.smartFilterDateFrom')}: {filter.date_from}</span>}
                        <span>
                          {t('search.sortBy')}: {getSortByLabel(filter.sort_by)} {getSortOrderLabel(filter.sort_order)}
                        </span>
                      </div>
                    </div>
                  </div>

                  {/* Desktop layout (single-line compact summary). */}
                  <div class="hidden sm:flex items-center gap-4">
                    <div class="flex items-center text-muted-foreground">
                      <GripVertical class="h-5 w-5" />
                    </div>
                    <div class="flex items-center gap-2 min-w-[180px]">
                      {getIconComponent(filter.icon)}
                      <span class="font-medium">
                        {lang.language !== 'zh' && filter.translations?.[lang.language]?.text ? filter.translations[lang.language].text : filter.name}
                      </span>
                    </div>
                    <div class="flex-1 text-sm text-muted-foreground truncate">
                      {filter.query && <span class="mr-2">Q: {filter.query}</span>}
                      {filter.newonly && <span class="mr-2 text-blue-500">{t('search.newOnly')}</span>}
                      {filter.untaggedonly && <span class="mr-2 text-orange-500">{t('search.untaggedOnly')}</span>}
                      {filter.date_from && <span class="mr-2">{t('settings.smartFilterDateFrom')}: {filter.date_from}</span>}
                      <span>
                        {t('search.sortBy')}: {getSortByLabel(filter.sort_by)} {getSortOrderLabel(filter.sort_order)}
                      </span>
                    </div>
                    <div class="flex items-center gap-2">
                      {index() === 0 && filters().length > 1 && (
                        <Button
                          variant="ghost"
                          size="icon"
                          onClick={() => handleMoveDown(index())}
                          class="h-8 w-8"
                          aria-label={t('common.moveDown')}
                          title={t('common.moveDown')}
                        >
                          <ChevronDown class="h-4 w-4" />
                        </Button>
                      )}
                      {index() > 0 && (
                        <Button
                          variant="ghost"
                          size="icon"
                          onClick={() => handleMoveUp(index())}
                          class="h-8 w-8"
                          aria-label={t('common.moveUp')}
                          title={t('common.moveUp')}
                        >
                          <ChevronUp class="h-4 w-4" />
                        </Button>
                      )}
                      <Switch
                        checked={filter.enabled}
                        onCheckedChange={() => handleToggle(filter.id)}
                        aria-label={filter.name}
                      />
                      <Button
                        variant="ghost"
                        size="icon"
                        onClick={() => handleEdit(filter)}
                        aria-label={t('common.edit')}
                        title={t('common.edit')}
                      >
                        <Pencil class="h-4 w-4" />
                      </Button>
                      <Button
                        variant="ghost"
                        size="icon"
                        onClick={() => handleDelete(filter.id)}
                        aria-label={t('common.delete')}
                        title={t('common.delete')}
                      >
                        <Trash2 class="h-4 w-4 text-destructive" />
                      </Button>
                    </div>
                  </div>
                </div>
              )}
            </For>
          </div>
        )}
      </div>

      <Dialog open={dialogOpen()} onOpenChange={setDialogOpen}>
        <DialogContent>
          <DialogBody class="space-y-4">
            <div class="grid grid-cols-2 gap-4">
              <div class="space-y-2">
                <label for={`${fieldId}-name-zh`} class="text-sm font-medium">{t('settings.smartFilterName')} (中文)</label>
                <Input
                  id={`${fieldId}-name-zh`}
                  value={formData().name || ''}
                  onChange={(e: any) => setFormData({ ...formData(), name: e.target.value })}
                  placeholder={t('settings.smartFilterNamePlaceholder')}
                />
              </div>
              <div class="space-y-2">
                <label for={`${fieldId}-name-en`} class="text-sm font-medium">{t('settings.smartFilterName')} (English)</label>
                <Input
                  id={`${fieldId}-name-en`}
                  value={formData().translations?.en?.text || ''}
                  onChange={(e: any) => setFormData({
                    ...formData(),
                    translations: {
                      ...formData().translations,
                      en: { ...formData().translations?.en, text: e.target.value }
                    }
                  })}
                  placeholder="English name"
                />
              </div>
            </div>

            <div class="space-y-2">
              <label class="text-sm font-medium">{t('settings.smartFilterIcon')}</label>
              <Select
                value={formData().icon || 'Filter'}
                onValueChange={(value: string) => setFormData({ ...formData(), icon: value })}
              >
                <SelectTrigger aria-label={t('settings.smartFilterIcon')}>
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <For each={ICON_OPTIONS}>
                    {(opt) => (
                      <SelectItem value={opt.value}>
                        <div class="flex items-center gap-2">
                          <Dynamic component={opt.icon} class="h-4 w-4" />
                          <span>{opt.label}</span>
                        </div>
                      </SelectItem>
                    )}
                  </For>
                </SelectContent>
              </Select>
            </div>

            <div class="space-y-2">
              <label for={`${fieldId}-query`} class="text-sm font-medium">{t('search.keyword')}</label>
              <Input
                id={`${fieldId}-query`}
                value={formData().query || ''}
                onChange={(e: any) => setFormData({ ...formData(), query: e.target.value })}
                placeholder={t('search.keywordPlaceholder')}
              />
            </div>

            <div class="grid grid-cols-2 gap-4">
              <div class="space-y-2">
                <label class="text-sm font-medium">{t('search.sortBy')}</label>
                <Select
                  value={formData().sort_by || '_default'}
                  onValueChange={(value: string) => setFormData({ ...formData(), sort_by: value })}
                >
                  <SelectTrigger aria-label={t('search.sortBy')}>
                    <SelectValue placeholder={t('settings.smartFilterDefault')} />
                  </SelectTrigger>
                  <SelectContent>
                    <For each={SORT_BY_OPTIONS}>
                      {(opt) => (
                        <SelectItem value={opt.value}>
                          {opt.value === '_default' ? t('settings.smartFilterDefault') : t(`home.${opt.label}`)}
                        </SelectItem>
                      )}
                    </For>
                  </SelectContent>
                </Select>
              </div>
              <div class="space-y-2">
                <label class="text-sm font-medium">{t('common.sort')}</label>
                <Select
                  value={formData().sort_order || 'desc'}
                  onValueChange={(value: string) => setFormData({ ...formData(), sort_order: value })}
                >
                  <SelectTrigger aria-label={t('common.sort')}>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    <SelectItem value="asc">{t('common.asc')}</SelectItem>
                    <SelectItem value="desc">{t('common.desc')}</SelectItem>
                  </SelectContent>
                </Select>
              </div>
            </div>

            <div class="grid grid-cols-2 gap-4">
              <div class="space-y-2">
                <label for={`${fieldId}-date-from`} class="text-sm font-medium">{t('settings.smartFilterDateFrom')}</label>
                <Input
                  id={`${fieldId}-date-from`}
                  value={formData().date_from || ''}
                  onChange={(e: any) => setFormData({ ...formData(), date_from: e.target.value })}
                  placeholder="-7 (7 days ago)"
                />
                <p class="text-xs text-muted-foreground">{t('settings.smartFilterDateFromHint')}</p>
              </div>
              <div class="space-y-2">
                <label for={`${fieldId}-date-to`} class="text-sm font-medium">{t('settings.smartFilterDateTo')}</label>
                <Input
                  id={`${fieldId}-date-to`}
                  value={formData().date_to || ''}
                  onChange={(e: any) => setFormData({ ...formData(), date_to: e.target.value })}
                  placeholder="0 (today)"
                />
              </div>
            </div>

            <div class="space-y-3 border-t pt-4">
              <div class="flex items-center justify-between">
                <label class="text-sm font-medium">{t('search.newOnly')}</label>
                <Switch
                  checked={formData().newonly || false}
                  onCheckedChange={(checked: boolean) => setFormData({ ...formData(), newonly: checked })}
                  aria-label={t('search.newOnly')}
                />
              </div>
              <div class="flex items-center justify-between">
                <label class="text-sm font-medium">{t('search.untaggedOnly')}</label>
                <Switch
                  checked={formData().untaggedonly || false}
                  onCheckedChange={(checked: boolean) => setFormData({ ...formData(), untaggedonly: checked })}
                  aria-label={t('search.untaggedOnly')}
                />
              </div>
            </div>
          </DialogBody>

          <DialogFooter>
            <Button variant="outline" onClick={() => setDialogOpen(false)}>
              {t('common.cancel')}
            </Button>
            <Button onClick={handleSave} disabled={!formData().name}>
              {t('common.save')}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </div>
  );
}
