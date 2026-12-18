const FOCUSABLE_SELECTOR = [
  'a[href]',
  'area[href]',
  'button:not([disabled])',
  'input:not([disabled]):not([type="hidden"])',
  'select:not([disabled])',
  'textarea:not([disabled])',
  'iframe',
  'object',
  'embed',
  '[contenteditable="true"]',
  '[tabindex]:not([tabindex="-1"])',
].join(',');

function isVisibleFocusable(el: HTMLElement): boolean {
  let node: HTMLElement | null = el;
  while (node) {
    if (node.hidden) return false;
    if (node.getAttribute('aria-hidden') === 'true') return false;
    if (node.hasAttribute('inert')) return false;
    const style = typeof window !== 'undefined' ? window.getComputedStyle(node) : null;
    if (style && (style.display === 'none' || style.visibility === 'hidden')) return false;
    node = node.parentElement;
  }
  return true;
}

export function getFocusableElements(container: HTMLElement | null): HTMLElement[] {
  if (!container) return [];
  return Array.from(container.querySelectorAll<HTMLElement>(FOCUSABLE_SELECTOR)).filter(isVisibleFocusable);
}

/**
 * Keeps Tab focus cycling inside the given container.
 * Returns true when the event was handled (prevented).
 */
export function trapFocusTab(container: HTMLElement, event: KeyboardEvent): boolean {
  if (event.key !== 'Tab') return false;
  const focusables = getFocusableElements(container);
  if (focusables.length === 0) {
    event.preventDefault();
    if (!container.hasAttribute('tabindex')) container.setAttribute('tabindex', '-1');
    container.focus({ preventScroll: true });
    return true;
  }

  const first = focusables[0];
  const last = focusables[focusables.length - 1];
  const active = document.activeElement instanceof HTMLElement ? document.activeElement : null;

  if (!active || !container.contains(active)) {
    event.preventDefault();
    (event.shiftKey ? last : first).focus({ preventScroll: true });
    return true;
  }

  if (event.shiftKey && active === first) {
    event.preventDefault();
    last.focus({ preventScroll: true });
    return true;
  }
  if (!event.shiftKey && active === last) {
    event.preventDefault();
    first.focus({ preventScroll: true });
    return true;
  }
  return false;
}

export function createFocusTrap(
  container: HTMLElement,
  options: { initialFocus?: HTMLElement | null } = {}
): () => void {
  const handler = (event: KeyboardEvent) => {
    trapFocusTab(container, event);
  };
  document.addEventListener('keydown', handler, true);

  const target = options.initialFocus ?? getFocusableElements(container)[0] ?? container;
  if (target === container && !container.hasAttribute('tabindex')) {
    container.setAttribute('tabindex', '-1');
  }
  target.focus({ preventScroll: true });

  return () => {
    document.removeEventListener('keydown', handler, true);
  };
}

/**
 * Traps focus inside the overlay, then returns focus to the element that was
 * focused before the overlay opened when the returned cleanup runs.
 */
export function activateFocusTrap(container: HTMLElement): () => void {
  const previouslyFocused = document.activeElement instanceof HTMLElement ? document.activeElement : null;
  const release = createFocusTrap(container);
  return () => {
    release();
    if (previouslyFocused && previouslyFocused.isConnected) {
      previouslyFocused.focus({ preventScroll: true });
    }
  };
}
