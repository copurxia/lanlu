import { omit, createSignal, createEffect, onSettled, For, Show, untrack } from "solid-js"
import { cn } from "@/lib/utils/utils"
import { Input } from "@/components/ui/input"
import { Popover, PopoverAnchor, PopoverContent } from "@/components/ui/popover"
import { useAutocomplete, TagSuggestion } from "@/hooks/use-autocomplete"
import { useLanguage } from "@/contexts/LanguageContext"
export type SearchInputHandle = {
  getInputValue: () => string
  focus: () => void
}

interface SearchInputProps {
  value: string
  onChange: (value: string) => void
  onSuggestionSelected?: (value: string, suggestion: TagSuggestion) => void
  placeholder?: string
  class?: string
  compact?: boolean
  ref?: any
  [key: string]: any
}

function applyRef(ref: any, value: any) {
  if (typeof ref === "function") {
    ref(value)
  } else if (Array.isArray(ref)) {
    ref.forEach((item) => applyRef(item, value))
  } else if (ref && typeof ref === "object") {
    ref.current = value
  }
}

export function SearchInput(props: SearchInputProps) {
  const rest = omit(props, 'value', 'onChange', 'onSuggestionSelected', 'placeholder', 'class', 'compact', 'ref')
  const languageCtx = useLanguage()
  const [inputValue, setInputValue] = createSignal<string>(() => props.value ?? "")
  const [mounted, setMounted] = createSignal(false)
  let inputEl: HTMLInputElement | undefined
  let suggestionsEl: HTMLDivElement | undefined
  let isProcessing = false

  const autocomplete = useAutocomplete({
    get language() { return languageCtx.language },
    maxResults: 10,
  })

  createEffect(
    () => props.value,
    (value) => {
      if (value !== untrack(() => inputValue())) {
        setInputValue(value ?? "")
      }
    }
  )

  const dropdownOpen = () => mounted() && autocomplete.showSuggestions && autocomplete.suggestions.length > 0

  const handleInputChange = (e: any) => {
    const newValue = e.target.value
    setInputValue(newValue)
    props.onChange(newValue)
    const words = newValue.split(/\s+/).filter((w: string) => w.trim())
    const lastWord = words[words.length - 1] || ""
    autocomplete.fetchSuggestions(lastWord)
  }

  const handleSelectSuggestion = (suggestion: TagSuggestion) => {
    if (isProcessing) return
    isProcessing = true

    try {
      const currentValue = inputValue().replace(/[+\s\t]+$/g, '')
      // `$` 后缀 = 后端搜索语法的精确标签匹配（走 metadata_tags 等值查询）
      const formattedValue = `${suggestion.value}$`
      const words = currentValue.trim().split(/\s+/).filter((w: string) => w.trim())

      if (words.length > 0) {
        words[words.length - 1] = formattedValue
      } else {
        words.push(formattedValue)
      }

      const newValue = words.join(' ')
      setInputValue(newValue)
      props.onChange(newValue)
      autocomplete.clearSuggestions()
      if (props.onSuggestionSelected) {
        props.onSuggestionSelected(newValue, suggestion)
      } else {
        inputEl?.focus()
      }
    } finally {
      setTimeout(() => { isProcessing = false }, 0)
    }
  }

  const handleInputKeyDown = (e: KeyboardEvent) => {
    autocomplete.handleKeyDown(e, handleSelectSuggestion)
  }

  const handleInputBlur = () => {
    if (!mounted()) return
    setTimeout(() => { autocomplete.setShowSuggestions(false) }, 200)
  }

  const handleInputFocus = () => {
    if (!mounted()) return
    if (inputValue() && autocomplete.suggestions.length > 0) {
      autocomplete.setShowSuggestions(true)
    }
  }

  createEffect(
    () => autocomplete.selectedIndex,
    (selectedIndex) => {
      if (!untrack(() => mounted())) return
      if (selectedIndex >= 0 && suggestionsEl) {
        const el = suggestionsEl.children[selectedIndex] as HTMLElement
        el?.scrollIntoView({ block: 'nearest' })
      }
    }
  )

  const handle: SearchInputHandle = {
    getInputValue: () => inputValue(),
    focus: () => inputEl?.focus(),
  }
  onSettled(() => {
    setMounted(true)
    applyRef(props.ref, handle)
    return () => {
      applyRef(props.ref, null)
    }
  })

  return (
    <Popover
      open={dropdownOpen()}
      onOpenChange={(open: boolean) => {
        if (!open) autocomplete.setShowSuggestions(false)
      }}
    >
      <PopoverAnchor asChild>
        <div class="relative">
          <Input
            ref={(el: any) => { inputEl = el }}
            value={inputValue()}
            onChange={handleInputChange}
            onKeyDown={handleInputKeyDown}
            onBlur={handleInputBlur}
            onFocus={handleInputFocus}
            placeholder={props.placeholder ?? "输入搜索关键词或标签"}
            class={cn(props.class, props.compact && "h-8 text-sm")}
            autocomplete="off"
            {...rest}
          />
          {autocomplete.loading && inputValue() && (
            <div class="absolute right-3 top-1/2 -translate-y-1/2">
              <div class="h-4 w-4 animate-spin rounded-full border-2 border-primary border-t-transparent" />
            </div>
          )}
        </div>
      </PopoverAnchor>
      <PopoverContent
        ref={(el: any) => { suggestionsEl = el }}
        align="start"
        sideOffset={4}
        onOpenAutoFocus={(e: Event) => e.preventDefault()}
        class="z-9999 w-(--radix-popover-trigger-width) max-h-60 overflow-auto rounded-md border border-input dark:border-input bg-popover dark:bg-popover p-0 shadow-lg backdrop-blur-none"
      >
        <For each={autocomplete.suggestions}>{(suggestion, index) => (
          <div
            class={cn(
              "px-3 py-2 cursor-pointer text-sm",
              index() === autocomplete.selectedIndex
                ? "bg-accent text-accent-foreground"
                : "hover:bg-accent hover:text-accent-foreground"
            )}
            onMouseDown={(e) => { e.preventDefault(); handleSelectSuggestion(suggestion) }}
            onMouseEnter={() => autocomplete.setSelectedIndex(index())}
          >
            <span class="font-medium">{suggestion.label}</span>
            <Show when={suggestion.label !== suggestion.value}>
              <span class="ml-2 text-muted-foreground text-xs">({suggestion.value})</span>
            </Show>
          </div>
        )}</For>
      </PopoverContent>
    </Popover>
  )
}
