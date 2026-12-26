import { createMemo, createSignal, For, onSettled } from "solid-js"
import { Button } from "@/components/ui/button"
import { ChevronLeft, ChevronRight } from '@lucide/solid'
import { useLanguage } from "@/contexts/LanguageContext"
import { cn } from "@/lib/utils/utils"

interface PaginationProps {
  currentPage: number
  totalPages: number
  onPageChange: (page: number) => void
  class?: string
}

export function Pagination(props: PaginationProps) {
  const { t } = useLanguage();
  const [maxVisiblePages, setMaxVisiblePages] = createSignal(5)

  onSettled(() => {
    const updateMaxVisiblePages = () => {
      setMaxVisiblePages(window.innerWidth < 768 ? 3 : 5)
    }

    updateMaxVisiblePages()
    window.addEventListener('resize', updateMaxVisiblePages)
    return () => window.removeEventListener('resize', updateMaxVisiblePages)
  })

  const pageInfo = createMemo(() => {
    const currentPage = props.currentPage
    const totalPages = props.totalPages
    const maxVisible = maxVisiblePages()
    let startPage = Math.max(0, currentPage - Math.floor(maxVisible / 2))
    const endPage = Math.min(totalPages - 1, startPage + maxVisible - 1)

    if (endPage - startPage < maxVisible - 1) {
      startPage = Math.max(0, endPage - maxVisible + 1)
    }

    const pages: number[] = []
    for (let i = startPage; i <= endPage; i++) {
      pages.push(i)
    }
    return { startPage, endPage, pages }
  })

  return (
    <div
      class={cn(
        // Keep defaults minimal; callers can add padding via `class`.
        "flex items-center justify-center space-x-1 sm:space-x-2 overflow-x-auto py-0",
        props.class ?? ""
      )}
    >
      <Button
        variant="outline"
        size="sm"
        onClick={() => props.onPageChange(0)}
        disabled={props.currentPage === 0}
        class="hidden sm:inline-flex"
      >
        {t('common.firstPage')}
      </Button>
      
      <Button
        variant="outline"
        size="sm"
        onClick={() => props.onPageChange(props.currentPage - 1)}
        disabled={props.currentPage === 0}
        aria-label={t('common.previous')}
        title={t('common.previous')}
      >
        <ChevronLeft class="w-4 h-4" />
      </Button>
      
      {pageInfo().startPage > 0 && (
        <>
          <Button
            variant="outline"
            size="sm"
            onClick={() => props.onPageChange(0)}
            class={props.currentPage === 0 ? "bg-primary text-primary-foreground" : ""}
          >
            1
          </Button>
          {pageInfo().startPage > 1 && <span class="px-2">...</span>}
        </>
      )}
      
      <For each={pageInfo().pages}>{(page) => (
        <Button
          variant="outline"
          size="sm"
          onClick={() => props.onPageChange(page)}
          class={props.currentPage === page ? "bg-primary text-primary-foreground" : ""}
        >
          {page + 1}
        </Button>
      )}</For>
      
      {pageInfo().endPage < props.totalPages - 1 && (
        <>
          {pageInfo().endPage < props.totalPages - 2 && <span class="px-2">...</span>}
          <Button
            variant="outline"
            size="sm"
            onClick={() => props.onPageChange(props.totalPages - 1)}
            class={props.currentPage === props.totalPages - 1 ? "bg-primary text-primary-foreground" : ""}
          >
            {props.totalPages}
          </Button>
        </>
      )}
      
      <Button
        variant="outline"
        size="sm"
        onClick={() => props.onPageChange(props.currentPage + 1)}
        disabled={props.currentPage === props.totalPages - 1}
        aria-label={t('common.next')}
        title={t('common.next')}
      >
        <ChevronRight class="w-4 h-4" />
      </Button>
      
      <Button
        variant="outline"
        size="sm"
        onClick={() => props.onPageChange(props.totalPages - 1)}
        disabled={props.currentPage === props.totalPages - 1}
        class="hidden sm:inline-flex"
      >
        {t('common.lastPage')}
      </Button>
    </div>
  )
}
