import { omit, createSignal, createEffect, onSettled, For, Show } from "solid-js"
import { Portal } from "@solidjs/web"
import { ExternalLink, X } from '@lucide/solid'
import { cn } from "@/lib/utils/utils"
import { Badge } from "@/components/ui/badge"
import { Input } from "@/components/ui/input"
import { useAutocomplete, TagSuggestion } from "@/hooks/use-autocomplete"
import { useLanguage } from "@/contexts/LanguageContext"
interface TagInputProps {
  value: string[]
  onChange: (tags: string[]) => void
  placeholder?: string
  class?: string
  enableAutocomplete?: boolean
  allowEmpty?: boolean
  [key: string]: any
}

export function TagInput(props: TagInputProps) {
  const rest = omit(props, 'value', 'onChange', 'placeholder', 'class', 'enableAutocomplete', 'allowEmpty')
  const languageCtx = useLanguage()
  const value = () => props.value ?? []
  const hasAutocomplete = () => props.enableAutocomplete ?? true
  const allowEmpty = () => props.allowEmpty ?? false
  const [inputValue, setInputValue] = createSignal("")
  const [dropdownPosition, setDropdownPosition] = createSignal({ top: 0, left: 0, width: 0 })
  let inputEl: HTMLInputElement | undefined
  let containerEl: HTMLDivElement | undefined
  let suggestionsEl: HTMLDivElement | undefined

  const autocomplete = useAutocomplete({
    get language() { return languageCtx.language },
    maxResults: 10,
    // Archive tag editor needs to suggest all tags, not just those already bound to archives.
    requireBoundTags: false,
    get filterFn() {
      return hasAutocomplete() ? (s: TagSuggestion) => !value().includes(s.value) : undefined
    },
  })

  const updateDropdownPosition = () => {
    if (containerEl) {
      const rect = containerEl.getBoundingClientRect()
      setDropdownPosition({
        top: rect.bottom + window.scrollY + 4,
        left: rect.left + window.scrollX,
        width: rect.width
      })
    }
  }

  createEffect(
    () => autocomplete.showSuggestions,
    (show) => {
      if (!show) return
      const handleScroll = () => updateDropdownPosition()
      const handleResize = () => updateDropdownPosition()
      window.addEventListener('scroll', handleScroll, true)
      window.addEventListener('resize', handleResize)
      return () => {
        window.removeEventListener('scroll', handleScroll, true)
        window.removeEventListener('resize', handleResize)
      }
    }
  )

  const handleInputChange = (e: any) => {
    const newValue = e.target.value
    setInputValue(newValue)
    if (hasAutocomplete()) {
      autocomplete.fetchSuggestions(newValue)
      updateDropdownPosition()
    }
  }

  const addTag = (tag: string) => {
    const currentValue = value()
    const newTag = tag.trim()
    const canAddEmpty = allowEmpty() && newTag === '' && !currentValue.includes('')
    if ((newTag && !currentValue.includes(newTag)) || canAddEmpty) {
      props.onChange([...currentValue, newTag])
    }
    setInputValue("")
    autocomplete.clearSuggestions()
  }

  const handleSelectSuggestion = (suggestion: TagSuggestion) => {
    // Store canonical tag (namespace:name) so we don't persist translated text into DB.
    addTag(suggestion.value)
    inputEl?.focus()
  }

  const handleInputKeyDown = (e: KeyboardEvent) => {
    if (autocomplete.handleKeyDown(e, handleSelectSuggestion)) return

    if (e.key === "Enter" || e.key === ",") {
      e.preventDefault()
      addTag(inputValue())
    } else if (e.key === "Backspace" && !inputValue() && value().length > 0) {
      props.onChange(value().slice(0, -1))
    }
  }

  const removeTag = (tagToRemove: string) => {
    props.onChange(value().filter((tag: string) => tag !== tagToRemove))
  }

  const handleInputBlur = () => {
    setTimeout(() => {
      autocomplete.setShowSuggestions(false)
      const currentValue = value()
      const newTag = inputValue().trim()
      const canAddEmpty = allowEmpty() && newTag === '' && !currentValue.includes('')
      if ((newTag && !currentValue.includes(newTag)) || canAddEmpty) {
        props.onChange([...currentValue, newTag])
        setInputValue("")
      }
    }, 200)
  }

  const handleInputFocus = () => {
    if (inputValue() && autocomplete.suggestions.length > 0) {
      updateDropdownPosition()
      autocomplete.setShowSuggestions(true)
    }
  }

  createEffect(
    () => autocomplete.selectedIndex,
    (selectedIndex) => {
      if (selectedIndex >= 0 && suggestionsEl) {
        const el = suggestionsEl.children[selectedIndex] as HTMLElement
        el?.scrollIntoView({ block: 'nearest' })
      }
    }
  )

  const dropdownContent = () => (
    <Show when={autocomplete.showSuggestions && autocomplete.suggestions.length > 0}>
      <div
        ref={(el: HTMLDivElement) => { suggestionsEl = el }}
        class="fixed z-9999 max-h-60 overflow-auto rounded-md border border-input bg-popover shadow-lg"
        style={{
          top: `${dropdownPosition().top}px`,
          left: `${dropdownPosition().left}px`,
          width: `${dropdownPosition().width}px`,
        }}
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
            <span class="font-medium">{suggestion.display}</span>
            <Show when={suggestion.display !== suggestion.value}>
              <span class="ml-2 text-muted-foreground text-xs">({suggestion.value})</span>
            </Show>
          </div>
        )}</For>
      </div>
    </Show>
  )

  return (
    <div class="relative" ref={(el: HTMLDivElement) => { containerEl = el }}>
      <div
        class={cn(
          "flex flex-wrap gap-2 items-center min-h-[42px] w-full rounded-md border border-input bg-background px-3 py-2 text-sm ring-offset-background focus-within:ring-2 focus-within:ring-ring focus-within:ring-offset-2",
          props.class
        )}
        onClick={() => inputEl?.focus()}
      >
        <For each={value()}>{(tag) => {
          const colonIdx = tag.indexOf(":")
          const namespace = colonIdx > 0 ? tag.slice(0, colonIdx).trim().toLowerCase() : ""
          const isSource = namespace === "source"
          const sourceValue = isSource ? tag.slice(colonIdx + 1).trim() : ""
          const sourceUrl = isSource && sourceValue ? (sourceValue.startsWith("http") ? sourceValue : `https://${sourceValue}`) : ""

          return (
            <Badge variant="secondary" class="gap-1 pr-1">
              {tag}
              {isSource && sourceUrl && (
                <a
                  href={sourceUrl}
                  target="_blank"
                  rel="noopener noreferrer"
                  class="hover:text-primary transition-colors"
                  title={sourceUrl}
                  onClick={(e) => e.stopPropagation()}
                >
                  <ExternalLink class="h-3 w-3" />
                </a>
              )}
              <button
                type="button"
                onClick={(e) => { e.stopPropagation(); removeTag(tag) }}
                class="rounded-sm outline-hidden ring-offset-background focus:ring-2 focus:ring-ring focus:ring-offset-2"
              >
                <X class="h-3 w-3 text-muted-foreground hover:text-foreground" />
              </button>
            </Badge>
          )
        }}</For>
        <Input
          ref={(el: any) => { inputEl = el }}
          value={inputValue()}
          onChange={handleInputChange}
          onKeyDown={handleInputKeyDown}
          onBlur={handleInputBlur}
          onFocus={handleInputFocus}
          placeholder={value().length === 0 ? (props.placeholder ?? "输入标签后按回车添加") : ""}
          class="flex-1 min-w-[80px] h-auto border-0 p-0 shadow-none focus-visible:ring-0 focus-visible:ring-offset-0"
          autocomplete="off"
          {...rest}
        />
      </div>
      {typeof document !== 'undefined' && (
        <Portal mount={document.body}>{dropdownContent()}</Portal>
      )}
      {autocomplete.loading && inputValue() && (
        <div class="absolute right-3 top-1/2 -translate-y-1/2">
          <div class="h-4 w-4 animate-spin rounded-full border-2 border-primary border-t-transparent" />
        </div>
      )}
    </div>
  )
}
