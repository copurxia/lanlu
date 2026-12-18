import { omit, createContext, createSignal, createTrackedEffect, onSettled, useContext } from 'solid-js';
import { Portal } from '@solidjs/web';
import { Check, ChevronDown, ChevronUp } from '@lucide/solid';
import { cn } from '@/lib/utils/utils';
import { applyRef } from '@/lib/utils/apply-ref';
import { useFloatingPosition } from '@/hooks/use-floating-position';
import { isFloatingPoint, type FloatingAnchor } from '@/lib/utils/floating-position';

type SelectContextValue = {
  value: () => string | undefined;
  setValue: (value: string) => void;
  open: () => boolean;
  setOpen: (open: boolean) => void;
  disabled: () => boolean;
  rect: () => DOMRect | undefined;
  setRect: (rect: DOMRect | undefined) => void;
  triggerEl: () => HTMLElement | undefined;
  setTriggerEl: (el: HTMLElement | undefined) => void;
  label: () => string | undefined;
  setLabel: (label: string | undefined) => void;
  labels: () => Record<string, string>;
  registerLabel: (value: string, label: string) => void;
  unregisterLabel: (value: string, label: string) => void;
};

const SelectContext = createContext<SelectContextValue | null>(null);

export function Select(props: Record<string, any>) {
  const rest = omit(props, 'value', 'defaultValue', 'onValueChange', 'disabled', 'children', 'open', 'onOpenChange');
  const [internal, setInternal] = createSignal<string | undefined>(props.defaultValue);
  const [openInternal, setOpenInternal] = createSignal(false);
  const [rect, setRect] = createSignal<DOMRect | undefined>();
  const [triggerEl, setTriggerEl] = createSignal<HTMLElement | undefined>();
  const [label, setLabel] = createSignal<string | undefined>();
  const [labelMap, setLabelMap] = createSignal<Record<string, string>>({});
  const value = () => (props.value !== undefined ? props.value : internal());
  const setValue = (next: string) => {
    if (props.value === undefined) setInternal(next);
    props.onValueChange?.(next);
  };
  const open = () => (props.open !== undefined ? !!props.open : openInternal());
  const setOpen = (next: boolean) => {
    if (props.open === undefined) setOpenInternal(next);
    props.onOpenChange?.(next);
  };
  const disabled = () => !!props.disabled;
  const registerLabel = (itemValue: string, itemLabel: string) => {
    setLabelMap((prev) => (prev[itemValue] === itemLabel ? prev : { ...prev, [itemValue]: itemLabel }));
  };
  const unregisterLabel = (itemValue: string, itemLabel: string) => {
    setLabelMap((prev) => {
      if (prev[itemValue] !== itemLabel) return prev;
      const next = { ...prev };
      delete next[itemValue];
      return next;
    });
  };
  return (
    <SelectContext
      value={{
        value,
        setValue,
        open,
        setOpen,
        disabled,
        rect,
        setRect,
        triggerEl,
        setTriggerEl,
        label,
        setLabel,
        labels: labelMap,
        registerLabel,
        unregisterLabel,
      }}
    >
      <div style={{ display: 'contents' }} {...rest}>{props.children}</div>
    </SelectContext>
  );
}

export function SelectGroup(props: Record<string, any>) {
  const rest = omit(props, 'children', 'class');
  return <div class={cn(props.class)} {...rest}>{props.children}</div>;
}

export function SelectValue(props: Record<string, any>) {
  const ctx = useContext(SelectContext);
  const hasCustomChildren = () => props.children !== undefined && props.children !== null;

  const mappedLabel = () => {
    const current = ctx?.value();
    if (current === undefined || current === null) return undefined;
    const map = ctx?.labels();
    const found = map ? map[String(current)] : undefined;
    return found !== undefined && found !== '' ? found : undefined;
  };

  const display = () => {
    if (hasCustomChildren()) return props.children;
    const mapped = mappedLabel();
    if (mapped !== undefined) return mapped;
    const current = ctx?.value();
    if (current !== undefined && current !== '') {
      return ctx?.label() ?? current;
    }
    return null;
  };

  const showPlaceholder = () => {
    if (hasCustomChildren()) return false;
    if (mappedLabel() !== undefined) return false;
    const current = ctx?.value();
    return current === undefined || current === null || current === '';
  };

  return (
    <span class="block truncate">
      {display()}
      {showPlaceholder() ? (
        <span class="text-muted-foreground">{props.placeholder}</span>
      ) : null}
    </span>
  );
}

export function SelectTrigger(props: Record<string, any>) {
  const ctx = useContext(SelectContext);
  const rest = omit(props, 'class', 'children', 'disabled');
  return (
    <button
      type="button"
      role="combobox"
      aria-expanded={ctx?.open() ? 'true' : 'false'}
      disabled={props.disabled ?? ctx?.disabled()}
      class={cn(
        'flex h-10 w-full items-center justify-between rounded-md border border-input bg-background px-3 py-2 text-sm ring-offset-background placeholder:text-muted-foreground focus:outline-hidden focus:ring-2 focus:ring-ring focus:ring-offset-2 disabled:cursor-not-allowed disabled:opacity-50 [&>span]:line-clamp-1',
        props.class
      )}
      onMouseDown={(e) => e.stopPropagation()}
      onClick={(e) => {
        if (props.disabled ?? ctx?.disabled()) return;
        ctx?.setTriggerEl(e.currentTarget);
        ctx?.setRect(e.currentTarget.getBoundingClientRect());
        ctx?.setOpen(!ctx.open());
      }}
      {...rest}
    >
      {props.children}
      <ChevronDown class="h-4 w-4 opacity-50" />
    </button>
  );
}

export function SelectContent(props: Record<string, any>) {
  const ctx = useContext(SelectContext);
  const rest = omit(props, 'class', 'children', 'position', 'style', 'ref');
  let contentRef: HTMLDivElement | undefined;

  const anchor = (): FloatingAnchor | undefined => {
    const triggerEl = ctx?.triggerEl();
    if (triggerEl && triggerEl.isConnected) {
      const rect = triggerEl.getBoundingClientRect();
      if (rect.width > 0 || rect.height > 0) return rect;
    }
    return ctx?.rect();
  };

  const floating = useFloatingPosition({
    open: () => !!ctx?.open(),
    anchor,
    align: () => 'start',
    side: () => 'bottom',
    sideOffset: () => 4,
  });

  const setRef = (el: HTMLDivElement) => {
    contentRef = el;
    floating.setContentEl(el);
    applyRef(props.ref, el);
  };

  const contentStyle = () => {
    const anchorValue = floating.anchor;
    const width = anchorValue && !isFloatingPoint(anchorValue) ? anchorValue.width : undefined;
    return {
      ...(props.style ?? {}),
      display: ctx?.open() ? undefined : 'none',
      ...(width && width > 0 ? { width: `${width}px` } : {}),
      ...floating.style,
    };
  };

  onSettled(() => {
    const onDocMouseDown = (e: MouseEvent) => {
      if (!ctx?.open()) return;
      if (contentRef && e.target instanceof Node && contentRef.contains(e.target)) return;
      ctx?.setOpen(false);
    };
    const onKeyDown = (e: KeyboardEvent) => {
      if (e.key === 'Escape' && ctx?.open()) ctx.setOpen(false);
    };
    document.addEventListener('mousedown', onDocMouseDown);
    document.addEventListener('keydown', onKeyDown);
    return () => {
      document.removeEventListener('mousedown', onDocMouseDown);
      document.removeEventListener('keydown', onKeyDown);
    };
  });

  return (
    <Portal>
      <div
        ref={(el) => setRef(el)}
        role="listbox"
        aria-hidden={ctx?.open() ? undefined : 'true'}
        class={cn(
          'fixed z-tooltip max-h-96 min-w-32 overflow-auto rounded-md border bg-popover p-1 text-popover-foreground shadow-md',
          props.class
        )}
        style={contentStyle()}
        {...rest}
      >
        {props.children}
      </div>
    </Portal>
  );
}

export function SelectLabel(props: Record<string, any>) {
  const rest = omit(props, 'class', 'children');
  return <div class={cn('py-1.5 pl-8 pr-2 text-sm font-semibold', props.class)} {...rest}>{props.children}</div>;
}

export function SelectItem(props: Record<string, any>) {
  const ctx = useContext(SelectContext);
  const rest = omit(props, 'class', 'children', 'value', 'disabled');
  const selected = () => ctx?.value() === props.value;
  let el: HTMLDivElement | undefined;
  let registeredLabel: string | null = null;

  const registerCurrent = (raw: string | null | undefined) => {
    if (props.value === undefined || props.value === null) return;
    const itemLabel = (raw ?? '').trim();
    if (!itemLabel) return;
    const key = String(props.value);
    if (registeredLabel === itemLabel) return;
    if (registeredLabel !== null) ctx?.unregisterLabel(key, registeredLabel);
    registeredLabel = itemLabel;
    ctx?.registerLabel(key, itemLabel);
  };

  createTrackedEffect(() => {
    const child = props.children;
    if (typeof child === 'string' || typeof child === 'number') {
      registerCurrent(String(child));
    }
  });

  onSettled(() => {
    if (el) registerCurrent(el.textContent);
    return () => {
      if (registeredLabel !== null && props.value !== undefined && props.value !== null) {
        ctx?.unregisterLabel(String(props.value), registeredLabel);
      }
    };
  });

  return (
    <div
      ref={(node) => { el = node; }}
      role="option"
      aria-selected={selected() ? 'true' : 'false'}
      data-disabled={props.disabled ? '' : undefined}
      class={cn(
        'relative flex w-full cursor-default select-none items-center rounded-sm py-1.5 pl-8 pr-2 text-sm outline-hidden hover:bg-accent hover:text-accent-foreground data-disabled:pointer-events-none data-disabled:opacity-50',
        props.class
      )}
      onClick={(e) => {
        if (props.disabled) return;
        ctx?.setValue(props.value);
        ctx?.setLabel(e.currentTarget.textContent?.trim());
        ctx?.setOpen(false);
      }}
      {...rest}
    >
      <span class="absolute left-2 flex h-3.5 w-3.5 items-center justify-center">
        {selected() && <Check class="h-4 w-4" />}
      </span>
      {props.children}
    </div>
  );
}

export function SelectSeparator(props: Record<string, any>) {
  const rest = omit(props, 'class');
  return <div class={cn('-mx-1 my-1 h-px bg-muted', props.class)} {...rest} />;
}

export function SelectScrollUpButton(_props: Record<string, any>) {
  return <div class="flex cursor-default items-center justify-center py-1"><ChevronUp class="h-4 w-4" /></div>;
}

export function SelectScrollDownButton(_props: Record<string, any>) {
  return <div class="flex cursor-default items-center justify-center py-1"><ChevronDown class="h-4 w-4" /></div>;
}
