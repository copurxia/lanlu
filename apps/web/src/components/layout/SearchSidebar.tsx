import { createSignal, createTrackedEffect } from 'solid-js';
import { DateRangePicker } from '@/components/ui/date-range-picker';
import { Button } from '@/components/ui/button';
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from '@/components/ui/select';
import { Switch } from '@/components/ui/switch';
import { SortAsc, SortDesc } from '@lucide/solid';
import { useLanguage } from '@/contexts/LanguageContext';
import { cn } from '@/lib/utils/utils';
import {
  DEFAULT_SEARCH_SORT_BY,
  normalizeSearchSortBy,
} from '@/lib/utils/constants';

interface SearchSidebarProps {
  noPadding?: boolean;
  onSearch: (params: {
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
  }) => void;
  loading?: boolean;
  filters: {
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
}

export function SearchSidebar(props: SearchSidebarProps) {
  const { t } = useLanguage();
  const [sortBy, setSortBy] = createSignal(normalizeSearchSortBy(props.filters.sortBy));
  const [sortOrder, setSortOrder] = createSignal(props.filters.sortOrder);
  const [dateFrom, setDateFrom] = createSignal(props.filters.dateFrom);
  const [dateTo, setDateTo] = createSignal(props.filters.dateTo);
  const [newonly, setNewonly] = createSignal(props.filters.newonly);
  const [untaggedonly, setUntaggedonly] = createSignal(props.filters.untaggedonly);
  const [favoriteonly, setFavoriteonly] = createSignal(props.filters.favoriteonly);
  const [groupbyTanks, setGroupbyTanks] = createSignal(props.filters.groupByTanks);

  createTrackedEffect(() => {
    const filters = props.filters;
    const nextSortBy = normalizeSearchSortBy(filters.sortBy);
    const nextSortOrder = filters.sortOrder;
    const nextDateFrom = filters.dateFrom;
    const nextDateTo = filters.dateTo;
    const nextNewonly = filters.newonly;
    const nextUntaggedonly = filters.untaggedonly;
    const nextFavoriteonly = filters.favoriteonly;
    const nextGroupByTanks = filters.groupByTanks;

    setSortBy(nextSortBy);
    setSortOrder(nextSortOrder);
    setDateFrom(nextDateFrom);
    setDateTo(nextDateTo);
    setNewonly(nextNewonly);
    setUntaggedonly(nextUntaggedonly);
    setFavoriteonly(nextFavoriteonly);
    setGroupbyTanks(nextGroupByTanks);
  });

  const handleSearch = () => {
    const categoryParam = props.filters.categoryId !== 'all' ? props.filters.categoryId : undefined;
    props.onSearch({
      sortBy: sortBy(),
      sortOrder: sortOrder(),
      dateFrom: dateFrom(),
      dateTo: dateTo(),
      newonly: newonly(),
      untaggedonly: untaggedonly(),
      favoriteonly: favoriteonly(),
      groupby_tanks: groupbyTanks(),
      category_id: categoryParam,
    });
  };

  const handleReset = () => {
    const categoryParam = props.filters.categoryId !== 'all' ? props.filters.categoryId : undefined;
    setSortBy(DEFAULT_SEARCH_SORT_BY);
    setSortOrder('desc');
    setDateFrom('');
    setDateTo('');
    setNewonly(false);
    setUntaggedonly(false);
    setFavoriteonly(false);
    setGroupbyTanks(true);
    props.onSearch({
      sortBy: DEFAULT_SEARCH_SORT_BY,
      sortOrder: 'desc',
      dateFrom: '',
      dateTo: '',
      newonly: false,
      untaggedonly: false,
      favoriteonly: false,
      groupby_tanks: true,
      category_id: categoryParam,
    });
  };

  return (
    <div class={cn('space-y-4 pt-4', props.noPadding ? '' : 'px-4 pb-4 sm:p-4')}>
      <div class="space-y-2">
        <DateRangePicker
          value={{ from: dateFrom(), to: dateTo() }}
          onChange={(next: { from?: string; to?: string }) => {
            setDateFrom(next.from || '');
            setDateTo(next.to || '');
          }}
          placeholder={t('search.dateRange')}
        />
      </div>

      <div class="space-y-2">
        <Select value={sortBy()} onValueChange={setSortBy}>
          <SelectTrigger aria-label={t('search.sortBy')} title={t('search.sortBy')}>
            <SelectValue />
          </SelectTrigger>
          <SelectContent>
            <SelectItem value="relevance">{t('home.relevance')}</SelectItem>
            <SelectItem value="lastread">{t('home.lastRead')}</SelectItem>
            <SelectItem value="created_at">{t('home.createdAt')}</SelectItem>
            <SelectItem value="release_at">{t('home.releaseAt')}</SelectItem>
            <SelectItem value="updated_at">{t('home.updatedAt')}</SelectItem>
            <SelectItem value="title">{t('home.titleSort')}</SelectItem>
            <SelectItem value="pagecount">{t('home.pageCount')}</SelectItem>
            <SelectItem value="_default">{t('settings.smartFilterDefault')}</SelectItem>
          </SelectContent>
        </Select>

        <div class="flex gap-2">
          <Button
            size="sm"
            variant={sortOrder() === 'asc' ? 'default' : 'outline'}
            onClick={() => setSortOrder('asc')}
            class="flex-1"
          >
            <SortAsc class="w-4 h-4 mr-1" />
            {t('common.asc')}
          </Button>
          <Button
            size="sm"
            variant={sortOrder() === 'desc' ? 'default' : 'outline'}
            onClick={() => setSortOrder('desc')}
            class="flex-1"
          >
            <SortDesc class="w-4 h-4 mr-1" />
            {t('common.desc')}
          </Button>
        </div>
      </div>

      <div class="space-y-2 border-y py-3">
        <div class="flex items-center justify-between">
          <label for="newonly" class="text-sm">
            {t('search.newOnly')}
          </label>
          <Switch
            id="newonly"
            checked={newonly()}
            onCheckedChange={setNewonly}
          />
        </div>

        <div class="flex items-center justify-between">
          <label for="untaggedonly" class="text-sm">
            {t('search.untaggedOnly')}
          </label>
          <Switch
            id="untaggedonly"
            checked={untaggedonly()}
            onCheckedChange={setUntaggedonly}
          />
        </div>

        <div class="flex items-center justify-between">
          <label for="favoriteonly" class="text-sm">
            {t('search.favoriteOnly')}
          </label>
          <Switch
            id="favoriteonly"
            checked={favoriteonly()}
            onCheckedChange={setFavoriteonly}
          />
        </div>

        <div class="flex items-center justify-between">
          <label for="groupbyTanks" class="text-sm">
            {t('search.groupByTanks')}
          </label>
          <Switch
            id="groupbyTanks"
            checked={groupbyTanks()}
            onCheckedChange={setGroupbyTanks}
          />
        </div>
      </div>

      <div class="flex gap-2">
        <Button onClick={handleSearch} disabled={props.loading} class="flex-1">
          {props.loading ? t('common.loading') : t('common.filter')}
        </Button>
        <Button variant="outline" onClick={handleReset} disabled={props.loading}>
          {t('common.reset')}
        </Button>
      </div>
    </div>
  );
}
