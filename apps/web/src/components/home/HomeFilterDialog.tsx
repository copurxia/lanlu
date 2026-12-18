import { clientOnly } from '@solidjs/web';
import { loadChunkWithRecovery } from '@/lib/utils/chunk-load-recovery';
import { Skeleton } from '@/components/ui/skeleton';
import { Dialog, DialogBody, DialogContent, DialogHeader, DialogTitle } from '@/components/ui/dialog';

export type HomeSearchFormParams = {
  query?: string;
  sortBy?: string;
  sortOrder?: string;
  dateFrom?: string;
  dateTo?: string;
  newonly?: boolean;
  untaggedonly?: boolean;
  favoriteonly?: boolean;
  groupby_tanks?: boolean;
  category_id?: string;
};

export type HomeFilterValues = {
  sortBy: string;
  sortOrder: string;
  dateFrom: string;
  dateTo: string;
  newonly: boolean;
  untaggedonly: boolean;
  favoriteonly: boolean;
  groupByTanks: boolean;
  categoryId: string;
};

function SearchSidebarFallback() {
  return (
    <div class="space-y-4 p-4">
      <Skeleton class="h-10 w-full" />
      <Skeleton class="h-10 w-full" />
      <Skeleton class="h-24 w-full" />
    </div>
  );
}

const SearchSidebar = clientOnly(
  () => loadChunkWithRecovery(() => import('@/components/layout/SearchSidebar')),
  {
    export: 'SearchSidebar',
    lazy: true,
  }
);

export function HomeFilterDialog(props: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  loading: boolean;
  filters: HomeFilterValues;
  onSearch: (params: HomeSearchFormParams) => void;
  t: (key: string) => string;
}) {
  return (
    <Dialog open={props.open} onOpenChange={(open) => props.onOpenChange(open)}>
      <DialogContent class="w-full">
        <DialogHeader class="px-4 py-3 border-b">
          <DialogTitle>{props.t('home.advancedFilter')}</DialogTitle>
        </DialogHeader>
        <DialogBody>
          {props.open ? (
            <SearchSidebar
              fallback={<SearchSidebarFallback />}
              noPadding
              onSearch={props.onSearch}
              loading={props.loading}
              filters={{
                sortBy: props.filters.sortBy,
                sortOrder: props.filters.sortOrder,
                dateFrom: props.filters.dateFrom,
                dateTo: props.filters.dateTo,
                newonly: props.filters.newonly,
                untaggedonly: props.filters.untaggedonly,
                favoriteonly: props.filters.favoriteonly,
                groupByTanks: props.filters.groupByTanks,
                categoryId: props.filters.categoryId,
              }}
            />
          ) : null}
        </DialogBody>
      </DialogContent>
    </Dialog>
  );
}
