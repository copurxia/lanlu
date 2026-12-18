export type FloatingAlign = 'start' | 'center' | 'end';
export type FloatingSide = 'bottom' | 'top';

export type FloatingRect = {
  top: number;
  right: number;
  bottom: number;
  left: number;
  width: number;
  height: number;
};

export type FloatingPoint = {
  x: number;
  y: number;
};

export type FloatingAnchor = FloatingRect | FloatingPoint;

export type FloatingSize = {
  width: number;
  height: number;
};

export type FloatingViewport = {
  width: number;
  height: number;
};

export type ComputeFloatingPositionOptions = {
  anchor: FloatingAnchor;
  panel: FloatingSize;
  viewport: FloatingViewport;
  align?: FloatingAlign;
  side?: FloatingSide;
  sideOffset?: number;
  margin?: number;
};

export type FloatingPosition = {
  top: number;
  left: number;
  placement: FloatingSide;
  maxHeight?: number;
  maxWidth?: number;
};

function clamp(value: number, min: number, max: number): number {
  if (max < min) return min;
  return Math.min(Math.max(value, min), max);
}

export function isFloatingPoint(anchor: FloatingAnchor): anchor is FloatingPoint {
  return 'x' in anchor && 'y' in anchor && !('width' in anchor);
}

export function toFloatingRect(anchor: FloatingAnchor): FloatingRect {
  if (isFloatingPoint(anchor)) {
    return {
      top: anchor.y,
      right: anchor.x,
      bottom: anchor.y,
      left: anchor.x,
      width: 0,
      height: 0,
    };
  }
  return anchor;
}

export function resolveFloatingAnchor(
  triggerEl: HTMLElement | undefined,
  fallbackRect: DOMRect | undefined,
  anchorPoint?: FloatingAnchor | null
): FloatingAnchor | undefined {
  if (anchorPoint) return anchorPoint;
  if (triggerEl && triggerEl.isConnected) {
    const rect = triggerEl.getBoundingClientRect();
    if (rect.width > 0 || rect.height > 0) return rect;
  }
  return fallbackRect;
}

export function getViewportSize(): FloatingViewport {
  if (typeof window === 'undefined') return { width: 0, height: 0 };
  const docEl = typeof document !== 'undefined' ? document.documentElement : undefined;
  return {
    width: docEl?.clientWidth || window.innerWidth || 0,
    height: docEl?.clientHeight || window.innerHeight || 0,
  };
}

export function computeFloatingPosition(options: ComputeFloatingPositionOptions): FloatingPosition {
  const viewportWidth = Math.max(0, options.viewport.width);
  const viewportHeight = Math.max(0, options.viewport.height);
  const margin = Math.max(0, options.margin ?? 8);
  const sideOffset = Math.max(0, options.sideOffset ?? 4);
  const align = options.align ?? 'start';
  const preferredSide = options.side ?? 'bottom';
  const anchor = toFloatingRect(options.anchor);

  const availableWidth = Math.max(0, viewportWidth - margin * 2);
  const availableHeight = Math.max(0, viewportHeight - margin * 2);
  const panelWidth = Math.max(0, options.panel.width);
  const panelHeight = Math.max(0, options.panel.height);
  const maxWidth = panelWidth > availableWidth ? Math.floor(availableWidth) : undefined;
  const effectiveWidth = Math.min(panelWidth, availableWidth);

  let left: number;
  if (align === 'center') {
    left = anchor.left + anchor.width / 2 - effectiveWidth / 2;
  } else if (align === 'end') {
    left = anchor.right - effectiveWidth;
  } else {
    left = anchor.left;
  }
  left = Math.round(clamp(left, margin, Math.max(margin, viewportWidth - margin - effectiveWidth)));

  const desiredTop = anchor.top - sideOffset;
  const desiredBottom = anchor.bottom + sideOffset;
  const spaceBelow = Math.max(0, viewportHeight - margin - desiredBottom);
  const spaceAbove = Math.max(0, desiredTop - margin);

  let placement: FloatingSide;
  if (preferredSide === 'top') {
    if (panelHeight <= spaceAbove) placement = 'top';
    else if (panelHeight <= spaceBelow) placement = 'bottom';
    else placement = spaceAbove >= spaceBelow ? 'top' : 'bottom';
  } else {
    if (panelHeight <= spaceBelow) placement = 'bottom';
    else if (panelHeight <= spaceAbove) placement = 'top';
    else placement = spaceBelow >= spaceAbove ? 'bottom' : 'top';
  }

  let available = placement === 'top' ? spaceAbove : spaceBelow;
  let maxHeight: number | undefined;
  let top: number;

  if (available <= 0) {
    placement = preferredSide;
    available = availableHeight;
    maxHeight = panelHeight > availableHeight ? Math.floor(availableHeight) : undefined;
    top = margin;
  } else if (panelHeight > available) {
    maxHeight = Math.floor(available);
    top = placement === 'bottom' ? desiredBottom : desiredTop - available;
  } else {
    top = placement === 'bottom' ? desiredBottom : desiredTop - panelHeight;
  }

  const renderedHeight = Math.min(panelHeight, maxHeight ?? panelHeight);
  top = Math.round(clamp(top, margin, Math.max(margin, viewportHeight - margin - renderedHeight)));

  return {
    top,
    left,
    placement,
    maxHeight,
    maxWidth,
  };
}

export function floatingPositionStyle(position: FloatingPosition | undefined): Record<string, string | undefined> {
  if (!position) return {};
  return {
    top: `${position.top}px`,
    left: `${position.left}px`,
    'max-height': position.maxHeight !== undefined ? `${position.maxHeight}px` : undefined,
    'max-width': position.maxWidth !== undefined ? `${position.maxWidth}px` : undefined,
    'overflow-y': position.maxHeight !== undefined ? 'auto' : undefined,
  };
}
