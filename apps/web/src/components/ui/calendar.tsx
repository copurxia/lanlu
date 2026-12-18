import { createMemo, createSignal, For, onSettled } from "solid-js"
import { zhCN, enUS } from "date-fns/locale"
import {
  addDays,
  addMonths,
  eachDayOfInterval,
  endOfMonth,
  endOfWeek,
  format,
  isAfter,
  isBefore,
  isSameDay,
  isSameMonth,
  isToday,
  startOfMonth,
  startOfWeek,
  subMonths,
} from "date-fns"
import { ChevronLeft, ChevronRight } from '@lucide/solid'

import { cn } from "@/lib/utils/utils"
import { buttonVariants } from "@/components/ui/button"
import { useLanguage } from "@/contexts/LanguageContext"
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select"

export interface DateRange {
  from?: Date
  to?: Date
}

interface CalendarProps {
  mode?: 'single' | 'range'
  selected?: Date | DateRange
  onSelect?: (selected: any) => void
  defaultMonth?: Date
  month?: Date
  onMonthChange?: (month: Date) => void
  numberOfMonths?: number
  showOutsideDays?: boolean
  initialFocus?: boolean
  class?: string
  classNames?: Record<string, string | undefined>
  [key: string]: any
}

const MONTHS = Array.from({ length: 12 }, (_, i) => i)

const defaultClassNames: Record<string, string> = {
  root: "relative",
  months: "flex flex-col sm:flex-row space-y-4 sm:space-x-4 sm:space-y-0",
  month: "space-y-2",
  month_caption: "relative items-center",
  caption_label: "text-sm font-medium",
  month_grid: "w-full border-collapse",
  weekdays: "",
  weekday: "text-muted-foreground rounded-md w-9 font-normal text-[0.8rem]",
  week: "",
  day: "h-9 w-9 text-center text-sm p-0 relative focus-within:relative focus-within:z-20",
  day_button: cn(
    buttonVariants({ variant: "ghost" }),
    "h-9 w-9 p-0 font-normal"
  ),
  selected:
    "bg-primary text-primary-foreground hover:bg-primary hover:text-primary-foreground focus:bg-primary focus:text-primary-foreground",
  range_start: "rounded-l-md",
  range_end: "rounded-r-md",
  range_middle: "bg-accent text-accent-foreground",
  today: "bg-accent text-accent-foreground",
  outside: "text-muted-foreground opacity-50",
  disabled: "text-muted-foreground opacity-50",
  hidden: "invisible",
}

interface MonthHeaderProps {
  displayMonth: Date
  monthIndex: number
  years: number[]
  formatMonth: (month: number) => string
  onNavigate: (targetMonth: Date, monthIndex: number) => void
}

function MonthHeader(props: MonthHeaderProps) {
  const [yearOpen, setYearOpen] = createSignal(false)
  const [monthOpen, setMonthOpen] = createSignal(false)

  const navigate = (mutate: (date: Date) => void) => {
    const newDate = new Date(props.displayMonth)
    mutate(newDate)
    props.onNavigate(newDate, props.monthIndex)
  }

  return (
    <div class="flex items-center justify-between px-1 py-2">
      <button
        type="button"
        onClick={() => navigate((date) => date.setMonth(date.getMonth() - 1))}
        class={cn(
          buttonVariants({ variant: "outline" }),
          "h-8 w-8 p-0 bg-transparent hover:bg-accent"
        )}
      >
        <ChevronLeft class="h-4 w-4" />
      </button>

      <div class="flex items-center gap-2">
        <Select
          open={yearOpen()}
          onOpenChange={setYearOpen}
          value={props.displayMonth.getFullYear().toString()}
          onValueChange={(value: string) => {
            navigate((date) => date.setFullYear(parseInt(value)))
          }}
        >
          <SelectTrigger class="h-8 w-24 px-2 text-sm font-medium border-none bg-transparent hover:bg-accent focus:ring-0">
            <SelectValue>{props.displayMonth.getFullYear()}</SelectValue>
          </SelectTrigger>
          <SelectContent onMouseDown={(e: MouseEvent) => e.stopPropagation()}>
            <For each={props.years}>
              {(year) => <SelectItem value={year.toString()}>{year}</SelectItem>}
            </For>
          </SelectContent>
        </Select>
        <Select
          open={monthOpen()}
          onOpenChange={setMonthOpen}
          value={props.displayMonth.getMonth().toString()}
          onValueChange={(value: string) => {
            navigate((date) => date.setMonth(parseInt(value)))
          }}
        >
          <SelectTrigger class="h-8 w-28 px-2 text-sm font-medium border-none bg-transparent hover:bg-accent focus:ring-0">
            <SelectValue>{props.formatMonth(props.displayMonth.getMonth())}</SelectValue>
          </SelectTrigger>
          <SelectContent onMouseDown={(e: MouseEvent) => e.stopPropagation()}>
            <For each={MONTHS}>
              {(month) => <SelectItem value={month.toString()}>{props.formatMonth(month)}</SelectItem>}
            </For>
          </SelectContent>
        </Select>
      </div>

      <button
        type="button"
        onClick={() => navigate((date) => date.setMonth(date.getMonth() + 1))}
        class={cn(
          buttonVariants({ variant: "outline" }),
          "h-8 w-8 p-0 bg-transparent hover:bg-accent"
        )}
      >
        <ChevronRight class="h-4 w-4" />
      </button>
    </div>
  )
}

function Calendar(props: CalendarProps) {
  const languageCtx = useLanguage()

  const locale = () => (languageCtx.language === 'zh' ? zhCN : enUS)
  const showOutsideDays = () => props.showOutsideDays ?? true

  const years = Array.from({ length: 100 }, (_, i) => new Date().getFullYear() - 50 + i)

  const formatMonth = (month: number) => {
    const date = new Date(new Date().getFullYear(), month, 1)
    return date.toLocaleDateString(languageCtx.language === 'zh' ? 'zh-CN' : 'en-US', { month: 'long' })
  }

  const classNames = createMemo<Record<string, string | undefined>>(() => ({
    ...defaultClassNames,
    ...(props.classNames ?? {}),
  }))

  const initialMonth = () => {
    let initial: Date | undefined = props.defaultMonth
    if (!initial) {
      const selected = props.selected
      if (selected instanceof Date) {
        initial = selected
      } else if (selected && (selected as DateRange).from) {
        initial = (selected as DateRange).from
      }
    }
    return startOfMonth(initial ?? new Date())
  }

  const [viewMonth, setViewMonth] = createSignal<Date>(() => initialMonth())
  const baseMonth = createMemo(() => startOfMonth(props.month ?? viewMonth()))

  const months = createMemo(() => {
    const count = Math.max(1, props.numberOfMonths ?? 1)
    const base = baseMonth()
    return Array.from({ length: count }, (_, i) => addMonths(base, i))
  })

  const weekdays = createMemo(() => {
    const loc = locale()
    const weekStart = startOfWeek(new Date(), { locale: loc })
    return Array.from({ length: 7 }, (_, i) => format(addDays(weekStart, i), 'EEEEEE', { locale: loc }))
  })

  const weeksFor = (monthDate: Date): Date[][] => {
    const loc = locale()
    const start = startOfWeek(startOfMonth(monthDate), { locale: loc })
    const end = endOfWeek(endOfMonth(monthDate), { locale: loc })
    const days = eachDayOfInterval({ start, end })
    const weeks: Date[][] = []
    for (let i = 0; i < days.length; i += 7) {
      weeks.push(days.slice(i, i + 7))
    }
    return weeks
  }

  const selectedRange = (): DateRange | undefined => {
    if (props.mode !== 'range') return undefined
    const selected = props.selected
    if (selected instanceof Date) return undefined
    return selected as DateRange | undefined
  }

  const isDaySelected = (day: Date): boolean => {
    if (props.mode === 'range') {
      const range = selectedRange()
      if (!range?.from) return false
      if (isSameDay(day, range.from)) return true
      if (range.to) {
        const start = isBefore(range.to, range.from) ? range.to : range.from
        const end = isBefore(range.to, range.from) ? range.from : range.to
        return !isBefore(day, start) && !isAfter(day, end)
      }
      return false
    }
    const selected = props.selected
    return selected instanceof Date ? isSameDay(day, selected) : false
  }

  const isRangeStart = (day: Date): boolean => {
    const range = selectedRange()
    return Boolean(range?.from && isSameDay(day, range.from))
  }

  const isRangeEnd = (day: Date): boolean => {
    const range = selectedRange()
    return Boolean(range?.to && isSameDay(day, range.to))
  }

  const handleNavigate = (targetDisplayMonth: Date, monthIndex: number) => {
    const nextView = subMonths(startOfMonth(targetDisplayMonth), monthIndex)
    setViewMonth(nextView)
    props.onMonthChange?.(targetDisplayMonth)
  }

  const handleDayClick = (day: Date) => {
    if (props.mode === 'range') {
      const range = selectedRange()
      const from = range?.from
      const to = range?.to
      let next: DateRange
      if (!from || to) {
        next = { from: day, to: undefined }
      } else if (isBefore(day, from)) {
        next = { from: day, to: from }
      } else {
        next = { from, to: day }
      }
      props.onSelect?.(next)
      return
    }

    const selected = props.selected
    const isSelected = selected instanceof Date && isSameDay(day, selected)
    props.onSelect?.(isSelected ? undefined : day)
  }

  let rootEl: HTMLDivElement | undefined

  onSettled(() => {
    if (!props.initialFocus) return
    const target =
      rootEl?.querySelector<HTMLButtonElement>('td[aria-selected="true"] button') ??
      rootEl?.querySelector<HTMLButtonElement>('button[data-day]')
    target?.focus()
  })

  return (
    <div
      ref={(el: HTMLDivElement) => { rootEl = el }}
      class={cn(classNames().root, "p-3", props.class)}
    >
      <div class={cn(classNames().months)}>
        <For each={months()}>
          {(displayMonth, monthIndex) => (
          <div class={cn(classNames().month)}>
            <div class={cn(classNames().month_caption)}>
              <MonthHeader
                displayMonth={displayMonth}
                monthIndex={monthIndex()}
                years={years}
                formatMonth={formatMonth}
                onNavigate={handleNavigate}
              />
            </div>
            <table class={cn(classNames().month_grid)} role="grid">
              <thead>
                <tr class={cn(classNames().weekdays)}>
                  <For each={weekdays()}>
                    {(weekday) => (
                      <th class={cn(classNames().weekday)} scope="col">{weekday}</th>
                    )}
                  </For>
                </tr>
              </thead>
              <tbody>
                <For each={weeksFor(displayMonth)}>
                  {(week) => (
                  <tr class={cn(classNames().week)}>
                    <For each={week}>
                      {(day) => {
                      const outside = !isSameMonth(day, displayMonth)
                      if (outside && !showOutsideDays()) {
                        return (
                          <td
                            class={cn(classNames().day, classNames().outside, classNames().hidden)}
                            role="gridcell"
                            aria-selected="false"
                          />
                        )
                      }

                      const selected = isDaySelected(day)
                      const rangeStart = isRangeStart(day)
                      const rangeEnd = isRangeEnd(day)
                      const rangeMiddle = selected && props.mode === 'range' && !rangeStart && !rangeEnd
                      const today = isToday(day)

                      return (
                        <td
                          role="gridcell"
                          aria-selected={selected ? 'true' : 'false'}
                          class={cn(
                            classNames().day,
                            outside && classNames().outside,
                            today && classNames().today,
                            selected && classNames().selected,
                            rangeStart && classNames().range_start,
                            rangeEnd && classNames().range_end,
                            rangeMiddle && classNames().range_middle
                          )}
                        >
                          <button
                            type="button"
                            data-day={format(day, 'yyyy-MM-dd')}
                            class={cn(classNames().day_button)}
                            onClick={() => handleDayClick(day)}
                          >
                            {day.getDate()}
                          </button>
                        </td>
                      )
                      }}
                    </For>
                  </tr>
                  )}
                </For>
              </tbody>
            </table>
          </div>
          )}
        </For>
      </div>
    </div>
  )
}

export { Calendar }
