import { createSignal, createTrackedEffect, onSettled } from 'solid-js';
import { Button } from '@/components/ui/button';
import { SearchInput, type SearchInputHandle } from '@/components/ui/search-input';
import { Search } from '@lucide/solid';
import { useNavigate, useLocation } from '@solidjs/router';
import { useLanguage } from '@/contexts/LanguageContext';

export type SearchBarHandle = {
  focus: () => void;
};

type SearchBarProps = {
  autoFocus?: boolean;
  onSubmitted?: () => void;
  compact?: boolean;
  ref?: any;
};

function applyRef(ref: any, value: any) {
  if (typeof ref === 'function') {
    ref(value);
  } else if (Array.isArray(ref)) {
    ref.forEach((item) => applyRef(item, value));
  } else if (ref && typeof ref === 'object') {
    ref.current = value;
  }
}

export function SearchBar(props: SearchBarProps) {
  const { t } = useLanguage();
  const location = useLocation();
  const searchParams = () => new URLSearchParams(location.search);
  const navigate = useNavigate();
  const [query, setQuery] = createSignal('');
  let searchInputRef: SearchInputHandle | null = null;

  createTrackedEffect(() => {
    const urlQuery = searchParams().get('q');
    setQuery(urlQuery || '');
  });

  createTrackedEffect(() => {
    if (!props.autoFocus) return;
    const id = window.setTimeout(() => searchInputRef?.focus?.(), 0);
    return () => window.clearTimeout(id);
  });

  const submitSearch = (rawValue?: string) => {
    const currentInputValue = rawValue ?? (searchInputRef?.getInputValue?.() || '');
    const searchQuery = currentInputValue.trim() || query().trim();

    const params = new URLSearchParams(searchParams().toString() || '');
    if (searchQuery) {
      params.set('q', searchQuery);
    } else {
      params.delete('q');
      if (params.get('sortby') === 'relevance') params.delete('sortby');
    }

    const queryString = params.toString();
    navigate(queryString ? '/?' + queryString : '/');
    props.onSubmitted?.();
  };

  const handleSubmit = (e: Event) => {
    e.preventDefault();
    submitSearch();
  };

  const handle: SearchBarHandle = {
    focus: () => searchInputRef?.focus?.(),
  };
  applyRef(props.ref, handle);
  onSettled(() => {
    return () => applyRef(props.ref, null);
  });

  return (
    <form onSubmit={handleSubmit} class="w-full">
      <div class="flex gap-2 items-center w-full">
        <div class="flex-1 min-w-0">
          <SearchInput
            ref={(h: SearchInputHandle | null) => { searchInputRef = h; }}
            placeholder={t('search.placeholder')}
            value={query()}
            onChange={setQuery}
            onSuggestionSelected={(newValue: string) => submitSearch(newValue)}
            compact={props.compact ?? true}
            class="w-full"
          />
        </div>
        <Button
          type="submit"
          size="icon"
          class={(props.compact ?? true) ? 'shrink-0 h-8 w-8' : 'shrink-0 h-10 w-10'}
        >
          <Search class="w-4 h-4" />
        </Button>
      </div>
    </form>
  );
}
