import { createSignal, createTrackedEffect, For, Show } from 'solid-js';
import { FolderPlus } from '@lucide/solid';
import { Button } from '@/components/ui/button';
import { Spinner } from '@/components/ui/spinner';
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogHeader,
  DialogTitle,
} from '@/components/ui/dialog';
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select';
import { CategoryService, type Category } from '@/lib/services/category-service';
import { useToast } from '@/hooks/use-toast';

type CategoryPickerDialogProps = {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  title?: string;
  description?: string;
  confirmLabel?: string;
  initialCategoryId?: number;
  loading?: boolean;
  onConfirm: (categoryId: number) => void | Promise<void>;
};

export function CategoryPickerDialog(props: CategoryPickerDialogProps) {
  const { error: toastError } = useToast();
  const [categories, setCategories] = createSignal<Category[]>([]);
  const [selectedCategory, setSelectedCategory] = createSignal('');
  const [loadingCategories, setLoadingCategories] = createSignal(false);

  let requestId = 0;

  createTrackedEffect(() => {
    const isOpen = props.open;
    if (!isOpen) {
      requestId += 1;
      return;
    }
    const initialCategoryId = props.initialCategoryId;
    const currentRequestId = (requestId += 1);
    setLoadingCategories(true);
    setCategories([]);
    setSelectedCategory('');
    void CategoryService.getAllCategories()
      .then((cats) => {
        if (currentRequestId !== requestId) return;
        const enabledCats = cats.filter((c) => c.enabled !== false);
        setCategories(enabledCats);
        if (initialCategoryId && enabledCats.some((c) => c.id === initialCategoryId)) {
          setSelectedCategory(String(initialCategoryId));
        } else if (enabledCats.length === 1) {
          setSelectedCategory(String(enabledCats[0].id));
        }
      })
      .catch(() => {
        if (currentRequestId === requestId) {
          toastError('加载分类列表失败');
        }
      })
      .finally(() => {
        if (currentRequestId === requestId) {
          setLoadingCategories(false);
        }
      });
    return () => {
      requestId += 1;
    };
  });

  const handleConfirm = () => {
    const value = selectedCategory();
    if (!value || props.loading) return;
    const categoryId = Number(value);
    if (!Number.isFinite(categoryId) || categoryId <= 0) return;
    void props.onConfirm(categoryId);
  };

  return (
    <Dialog open={props.open} onOpenChange={props.onOpenChange}>
      <DialogContent class="max-w-md p-0 gap-0">
        <DialogHeader class="p-6 pb-0">
          <DialogTitle>{props.title || '选择目标分类'}</DialogTitle>
          <Show when={props.description}>
            <DialogDescription>{props.description}</DialogDescription>
          </Show>
        </DialogHeader>

        <div class="p-6 space-y-6">
          <Show
            when={!loadingCategories()}
            fallback={
              <div class="flex items-center justify-center py-6 text-sm text-muted-foreground">
                <Spinner class="h-4 w-4 mr-2" />
                加载分类中...
              </div>
            }
          >
            <Show
              when={categories().length > 0}
              fallback={
                <div class="rounded-lg border border-dashed p-4 text-center text-sm text-muted-foreground">
                  暂无可用分类，请先在设置中创建或启用一个分类。
                </div>
              }
            >
              <div class="space-y-2">
                <label class="text-sm font-medium">目标分类</label>
                <Select value={selectedCategory()} onValueChange={setSelectedCategory}>
                  <SelectTrigger>
                    <SelectValue placeholder="选择分类..." />
                  </SelectTrigger>
                  <SelectContent>
                    <For each={categories()}>
                      {(category) => (
                        <SelectItem value={String(category.id)}>
                          {category.name}
                        </SelectItem>
                      )}
                    </For>
                  </SelectContent>
                </Select>
              </div>
            </Show>
          </Show>

          <div class="flex items-center justify-end gap-3">
            <Button
              variant="ghost"
              size="sm"
              onClick={() => props.onOpenChange(false)}
              disabled={props.loading}
            >
              取消
            </Button>
            <Button
              size="sm"
              onClick={handleConfirm}
              disabled={props.loading || loadingCategories() || !selectedCategory()}
            >
              {props.loading ? (
                <Spinner class="h-4 w-4 mr-2" />
              ) : (
                <FolderPlus class="h-4 w-4 mr-2" />
              )}
              {props.confirmLabel || '确认'}
            </Button>
          </div>
        </div>
      </DialogContent>
    </Dialog>
  );
}
