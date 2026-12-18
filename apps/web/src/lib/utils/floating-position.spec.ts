import { describe, expect, it } from 'vitest';

import { computeFloatingPosition, floatingPositionStyle } from './floating-position';

const viewport = { width: 1000, height: 800 };

describe('computeFloatingPosition', () => {
  it('places a panel below a start-aligned anchor', () => {
    const position = computeFloatingPosition({
      anchor: { top: 100, bottom: 140, left: 120, right: 240, width: 120, height: 40 },
      panel: { width: 200, height: 180 },
      viewport,
    });
    expect(position).toMatchObject({ top: 144, left: 120, placement: 'bottom' });
    expect(position.maxHeight).toBeUndefined();
    expect(position.maxWidth).toBeUndefined();
  });

  it('aligns to the end edge and clamps inside the right viewport margin', () => {
    const position = computeFloatingPosition({
      anchor: { top: 100, bottom: 140, left: 940, right: 1000, width: 60, height: 40 },
      panel: { width: 220, height: 180 },
      viewport,
      align: 'end',
    });
    expect(position.left).toBe(1000 - 8 - 220);
    expect(position.left + 220).toBeLessThanOrEqual(1000 - 8);

    const overflowing = computeFloatingPosition({
      anchor: { top: 100, bottom: 140, left: 980, right: 1040, width: 60, height: 40 },
      panel: { width: 220, height: 180 },
      viewport,
      align: 'start',
    });
    expect(overflowing.left).toBe(1000 - 8 - 220);
  });

  it('centers over the anchor and clamps near the left edge', () => {
    const position = computeFloatingPosition({
      anchor: { top: 100, bottom: 140, left: 20, right: 80, width: 60, height: 40 },
      panel: { width: 200, height: 180 },
      viewport,
      align: 'center',
    });
    expect(position.left).toBe(8);
  });

  it('flips above the anchor when there is not enough room below', () => {
    const position = computeFloatingPosition({
      anchor: { top: 700, bottom: 740, left: 100, right: 200, width: 100, height: 40 },
      panel: { width: 200, height: 180 },
      viewport,
      sideOffset: 4,
    });
    expect(position.placement).toBe('top');
    expect(position.top).toBe(696 - 180);
    expect(position.maxHeight).toBeUndefined();
  });

  it('limits panel height when neither side has enough room', () => {
    const position = computeFloatingPosition({
      anchor: { top: 380, bottom: 420, left: 100, right: 200, width: 100, height: 40 },
      panel: { width: 200, height: 500 },
      viewport,
      sideOffset: 4,
    });
    expect(position.placement).toBe('bottom');
    expect(position.top).toBe(424);
    expect(position.maxHeight).toBe(800 - 8 - 424);
    expect(position.top + (position.maxHeight ?? 0)).toBe(800 - 8);
  });

  it('handles point anchors for context menus near edges', () => {
    const topLeft = computeFloatingPosition({
      anchor: { x: 900, y: 700 },
      panel: { width: 208, height: 260 },
      viewport,
      sideOffset: 0,
    });
    expect(topLeft.left).toBe(1000 - 8 - 208);
    expect(topLeft.placement).toBe('top');
    expect(topLeft.top).toBe(700 - 260);

    const corner = computeFloatingPosition({
      anchor: { x: 995, y: 795 },
      panel: { width: 208, height: 260 },
      viewport,
      sideOffset: 0,
    });
    expect(corner.left).toBe(1000 - 8 - 208);
    expect(corner.placement).toBe('top');
    expect(corner.top).toBe(800 - 8 - 260);
    expect(corner.maxHeight).toBeUndefined();

    const fullHeightAnchor = computeFloatingPosition({
      anchor: { top: 0, bottom: 800, left: 0, right: 1000, width: 1000, height: 800 },
      panel: { width: 208, height: 1000 },
      viewport,
      sideOffset: 0,
    });
    expect(fullHeightAnchor.top).toBe(8);
    expect(fullHeightAnchor.maxHeight).toBe(800 - 16);
  });

  it('limits width to the viewport when the panel is wider than the screen', () => {
    const position = computeFloatingPosition({
      anchor: { top: 10, bottom: 50, left: 10, right: 50, width: 40, height: 40 },
      panel: { width: 1200, height: 100 },
      viewport,
    });
    expect(position.maxWidth).toBe(1000 - 16);
    expect(position.left).toBe(8);
  });

  it('treats DOMRect-like anchors with x/y properties as rectangles, not points', () => {
    const rect = {
      x: 1080,
      y: 12,
      top: 12,
      left: 1080,
      right: 1120,
      bottom: 52,
      width: 40,
      height: 40,
    };
    const position = computeFloatingPosition({
      anchor: rect,
      panel: { width: 224, height: 203 },
      viewport: { width: 1280, height: 800 },
      align: 'end',
      sideOffset: 4,
    });
    expect(position.left).toBe(1120 - 224);
    expect(position.top).toBe(52 + 4);
  });

  it('builds inline styles with scrollable height when constrained', () => {
    const style = floatingPositionStyle({
      top: 424,
      left: 120,
      placement: 'bottom',
      maxHeight: 300,
      maxWidth: 240,
    });
    expect(style).toEqual({
      top: '424px',
      left: '120px',
      'max-height': '300px',
      'max-width': '240px',
      'overflow-y': 'auto',
    });
    expect(floatingPositionStyle(undefined)).toEqual({});
  });
});
