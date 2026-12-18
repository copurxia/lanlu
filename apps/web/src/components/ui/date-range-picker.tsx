import { createEffect, createSignal, onSettled, Show } from 'solid-js';
import { Calendar as CalendarIcon, X } from '@lucide/solid';

import { Button, buttonVariants } from '@/components/ui/button';
import { Calendar, type DateRange } from '@/components/ui/calendar';
import { Popover, PopoverContent, PopoverTrigger } from '@/components/ui/popover';
import { Dialog, DialogBody, DialogContent, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { useLanguage } from '@/contexts/LanguageContext';
import { cn } from '@/lib/utils/utils';

interface DateRangePickerValue {
  from?: string;
  to?: string;
}

interface DateRangePickerProps {
  value?: DateRangePickerValue;
  onChange: (value: DateRangePickerValue) => void;
  placeholder?: string;
  class?: string;
}

function parseYmd(value?: string): Date | undefined {
  if (!value) return undefined;
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value);
  if (!match) return undefined;
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  if (!Number.isFinite(year) || !Number.isFinite(month) || !Number.isFinite(day)) return undefined;
  const date = new Date(year, month - 1, day);
  if (date.getFullYear() !== year || date.getMonth() !== month - 1 || date.getDate() !== day) return undefined;
  return date;
}

function toYmd(date: Date): string {
  const year = date.getFullYear();
  const month = String(date.getMonth() + 1).padStart(2, '0');
  const day = String(date.getDate()).padStart(2, '0');
  return `${year}-${month}-${day}`;
}

function parseRange(value?: DateRangePickerValue): DateRange | undefined {
  const from = parseYmd(value?.from);
  const to = parseYmd(value?.to);
  if (!from && !to) return undefined;
  return { from, to };
}

interface TriggerButtonProps {
  ariaLabel: string;
  labelText: string;
  hasSelection: boolean;
  onOpen: () => void;
}

function TriggerButton(props: TriggerButtonProps) {
  return (
    <button
      type="button"
      aria-label={props.ariaLabel}
      title={props.ariaLabel}
      onClick={() => props.onOpen()}
      class={cn(buttonVariants({ variant: 'outline' }), 'w-full justify-start font-normal pr-14')}
    >
      <span class={cn('min-w-0 truncate', !props.hasSelection && 'text-muted-foreground')}>{props.labelText}</span>
    </button>
  );
}

export function DateRangePicker(props: DateRangePickerProps) {
  const languageCtx = useLanguage();
  const t = languageCtx.t;
  const ariaLabel = () => props.placeholder || t('search.dateRange');
  const [open, setOpen] = createSignal(false);
  const [drawerOpen, setDrawerOpen] = createSignal(false);
  const [isMobile, setIsMobile] = createSignal(false);
  const [range, setRange] = createSignal<DateRange | undefined>(() => parseRange(props.value));

  createEffect(
    () => [props.value?.from, props.value?.to] as const,
    ([fromValue, toValue]) => {
      const from = parseYmd(fromValue);
      const to = parseYmd(toValue);
      if (!from && !to) {
        setRange(undefined);
        return;
      }
      setRange({ from, to });
    }
  );

  onSettled(() => {
    if (typeof window === 'undefined') return;
    const mql = window.matchMedia('(max-width: 639px)');
    const onMediaChange = (e: MediaQueryListEvent) => setIsMobile(e.matches);
    setIsMobile(mql.matches);
    mql.addEventListener('change', onMediaChange);
    return () => mql.removeEventListener('change', onMediaChange);
  });

  const [draftRange, setDraftRange] = createSignal<DateRange | undefined>(() => range());

  createEffect(
    () => [drawerOpen(), range()] as const,
    ([isOpen, currentRange]) => {
      if (!isOpen) return;
      setDraftRange(currentRange);
    }
  );

  const formatDate = (date: Date) => {
    if (languageCtx.language === 'zh') {
      return date.toLocaleDateString('zh-CN', {
        year: 'numeric',
        month: '2-digit',
        day: '2-digit',
      });
    }
    return date.toLocaleDateString('en-US', {
      year: 'numeric',
      month: '2-digit',
      day: '2-digit',
    });
  };

  const labelText = () => {
    const currentRange = range();
    if (!currentRange?.from) return ariaLabel();
    if (!currentRange.to) return formatDate(currentRange.from);
    return `${formatDate(currentRange.from)} - ${formatDate(currentRange.to)}`;
  };

  const hasValue = () => Boolean(props.value?.from || props.value?.to);
  const classInput = () => props.class;

  const handleTriggerReset = (e: MouseEvent) => {
    e.preventDefault();
    e.stopPropagation();
    setRange(undefined);
    props.onChange({ from: '', to: '' });
    setOpen(false);
    setDrawerOpen(false);
  };

  return (
    <Show
      when={isMobile()}
      fallback={
        <Popover open={open()} onOpenChange={setOpen}>
          <div class={cn('relative w-full', classInput())}>
            <PopoverTrigger asChild>
              <TriggerButton
                ariaLabel={ariaLabel()}
                labelText={labelText()}
                hasSelection={Boolean(range()?.from)}
                onOpen={() => setOpen(true)}
              />
            </PopoverTrigger>

            {hasValue() ? (
              <button
                type="button"
                class="absolute right-9 top-1/2 -translate-y-1/2 inline-flex h-7 w-7 items-center justify-center rounded text-muted-foreground hover:text-foreground focus-visible:outline-hidden focus-visible:ring-2 focus-visible:ring-ring"
                aria-label={t('common.reset')}
                title={t('common.reset')}
                onClick={handleTriggerReset}
              >
                <X class="h-4 w-4" />
              </button>
            ) : null}

            <CalendarIcon
              class="pointer-events-none absolute right-3 top-1/2 -translate-y-1/2 h-4 w-4 text-muted-foreground"
              aria-hidden="true"
            />
          </div>

          <PopoverContent class="w-auto p-0" align="start">
            <Calendar
              mode="range"
              defaultMonth={range()?.from}
              selected={range()}
              onSelect={(next) => {
                setRange(next);
                props.onChange({
                  from: next?.from ? toYmd(next.from) : '',
                  to: next?.to ? toYmd(next.to) : '',
                });
              }}
              numberOfMonths={2}
              initialFocus
              class="rounded-lg border shadow-xs"
            />
          </PopoverContent>
        </Popover>
      }
    >
      <>
      <div class={cn('relative w-full', classInput())}>
        <TriggerButton
          ariaLabel={ariaLabel()}
          labelText={labelText()}
          hasSelection={Boolean(range()?.from)}
          onOpen={() => setDrawerOpen(true)}
        />

        {hasValue() ? (
          <button
            type="button"
            class="absolute right-9 top-1/2 -translate-y-1/2 inline-flex h-7 w-7 items-center justify-center rounded text-muted-foreground hover:text-foreground focus-visible:outline-hidden focus-visible:ring-2 focus-visible:ring-ring"
            aria-label={t('common.reset')}
            title={t('common.reset')}
            onClick={handleTriggerReset}
          >
            <X class="h-4 w-4" />
          </button>
        ) : null}

        <CalendarIcon
          class="pointer-events-none absolute right-3 top-1/2 -translate-y-1/2 h-4 w-4 text-muted-foreground"
          aria-hidden="true"
        />
      </div>

      <Dialog open={drawerOpen()} onOpenChange={setDrawerOpen}>
        <DialogContent class="w-full">
          <DialogHeader class="px-4 py-3 border-b">
            <DialogTitle class="text-center">{t('search.dateRange')}</DialogTitle>
          </DialogHeader>
          <DialogBody class="px-4 py-4">
            <div class="flex flex-col gap-3">
              <Calendar
                mode="range"
                defaultMonth={draftRange()?.from}
                selected={draftRange()}
                onSelect={(next) => setDraftRange(next)}
                numberOfMonths={1}
                initialFocus
                class="rounded-lg border shadow-xs"
              />

              <div class="flex gap-2">
                <Button
                  type="button"
                  variant="outline"
                  class="flex-1"
                  onClick={() => {
                    props.onChange({ from: '', to: '' });
                    setDrawerOpen(false);
                  }}
                >
                  {t('common.reset')}
                </Button>
                <Button
                  type="button"
                  class="flex-1"
                  onClick={() => {
                    const nextFrom = draftRange()?.from;
                    const nextTo = draftRange()?.to;
                    props.onChange({
                      from: nextFrom ? toYmd(nextFrom) : '',
                      to: nextTo ? toYmd(nextTo) : '',
                    });
                    setDrawerOpen(false);
                  }}
                >
                  {t('common.confirm')}
                </Button>
              </div>
            </div>
          </DialogBody>
        </DialogContent>
      </Dialog>
      </>
    </Show>
  );
}
