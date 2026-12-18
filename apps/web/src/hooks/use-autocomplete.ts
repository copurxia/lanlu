import { createSignal, onSettled } from "solid-js"
import { TagService } from "@/lib/services/tag-service"

export interface TagSuggestion {
  value: string;   // 原始标签 (namespace:name)
  label: string;   // 翻译文本
  display: string; // 显示文本 (namespace:翻译文本)
}

export interface UseAutocompleteOptions {
  language: string;
  maxResults?: number;
  debounceMs?: number;
  minQueryLength?: number;
  requireBoundTags?: boolean;
  filterFn?: (suggestion: TagSuggestion) => boolean;
}

export interface UseAutocompleteReturn {
  suggestions: TagSuggestion[];
  loading: boolean;
  showSuggestions: boolean;
  selectedIndex: number;
  setSelectedIndex: (value: number | ((prev: number) => number)) => void;
  setShowSuggestions: (value: boolean | ((prev: boolean) => boolean)) => void;
  fetchSuggestions: (query: string) => void;
  clearSuggestions: () => void;
  handleKeyDown: (e: KeyboardEvent, onSelect: (suggestion: TagSuggestion) => void) => boolean;
}

export function useAutocomplete(options: UseAutocompleteOptions): UseAutocompleteReturn {
  const [suggestions, setSuggestions] = createSignal<TagSuggestion[]>([]);
  const [loading, setLoading] = createSignal(false);
  const [showSuggestions, setShowSuggestionsState] = createSignal(false);
  const [selectedIndex, setSelectedIndexState] = createSignal(-1);
  let debounceTimer: ReturnType<typeof setTimeout> | null = null;

  // 清理防抖
  onSettled(() => {
    return () => {
      if (debounceTimer) {
        clearTimeout(debounceTimer);
      }
    };
  });

  const setShowSuggestions = (value: boolean | ((prev: boolean) => boolean)) => {
    if (typeof value === "function") {
      setShowSuggestionsState((prev) => value(prev));
    } else {
      setShowSuggestionsState(value);
    }
  };

  const setSelectedIndex = (value: number | ((prev: number) => number)) => {
    if (typeof value === "function") {
      setSelectedIndexState((prev) => value(prev));
    } else {
      setSelectedIndexState(value);
    }
  };

  const doFetch = async (query: string) => {
    const minQueryLength = options.minQueryLength ?? 1;
    const maxResults = options.maxResults ?? 10;
    const requireBoundTags = options.requireBoundTags ?? true;

    if (query.length < minQueryLength) {
      setSuggestions([]);
      setShowSuggestionsState(false);
      return;
    }

    setLoading(true);
    try {
      const results = await TagService.autocomplete(query, options.language, maxResults, requireBoundTags);
      const filterFn = options.filterFn;
      const filtered = filterFn ? results.filter(filterFn) : results;
      setSuggestions(filtered);
      setShowSuggestionsState(filtered.length > 0);
      setSelectedIndexState(-1);
    } catch (error) {
      console.error('自动补全搜索失败:', error);
      setSuggestions([]);
      setShowSuggestionsState(false);
    } finally {
      setLoading(false);
    }
  };

  const fetchSuggestions = (query: string) => {
    if (debounceTimer) {
      clearTimeout(debounceTimer);
    }
    const debounceMs = options.debounceMs ?? 200;
    debounceTimer = setTimeout(() => {
      void doFetch(query);
    }, debounceMs);
  };

  const clearSuggestions = () => {
    setSuggestions([]);
    setShowSuggestionsState(false);
    setSelectedIndexState(-1);
  };

  const handleKeyDown = (
    e: KeyboardEvent,
    onSelect: (suggestion: TagSuggestion) => void
  ): boolean => {
    const currentSuggestions = suggestions();
    const currentIndex = selectedIndex();
    if (!showSuggestions() || currentSuggestions.length === 0) {
      return false;
    }

    if (e.key === "ArrowDown") {
      e.preventDefault();
      setSelectedIndexState(prev => prev < currentSuggestions.length - 1 ? prev + 1 : 0);
      return true;
    }
    if (e.key === "ArrowUp") {
      e.preventDefault();
      setSelectedIndexState(prev => prev > 0 ? prev - 1 : currentSuggestions.length - 1);
      return true;
    }
    if (e.key === "Enter" && currentIndex >= 0) {
      e.preventDefault();
      onSelect(currentSuggestions[currentIndex]);
      return true;
    }
    if (e.key === "Escape") {
      e.preventDefault();
      setShowSuggestionsState(false);
      setSelectedIndexState(-1);
      return true;
    }
    return false;
  };

  return {
    get suggestions() {
      return suggestions();
    },
    get loading() {
      return loading();
    },
    get showSuggestions() {
      return showSuggestions();
    },
    get selectedIndex() {
      return selectedIndex();
    },
    setSelectedIndex,
    setShowSuggestions,
    fetchSuggestions,
    clearSuggestions,
    handleKeyDown,
  };
}
