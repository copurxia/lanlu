import { describe, expect, it } from 'vitest';
import { computeAvatarDrawGeometry, getAuthErrorMessage } from './auth-section-utils';

describe('computeAvatarDrawGeometry', () => {
  it('covers the square and centers when zoom is 1', () => {
    const g = computeAvatarDrawGeometry(100, 200, 100, 1, { x: 0, y: 0 });
    expect(g.dw).toBe(200);
    expect(g.dh).toBe(100);
    expect(g.dx).toBe(-50);
    expect(g.dy).toBe(0);
  });

  it('scales around the center when zoomed', () => {
    const g = computeAvatarDrawGeometry(100, 100, 100, 2, { x: 10, y: -10 });
    expect(g.dw).toBe(200);
    expect(g.dh).toBe(200);
    expect(g.dx).toBe(-40);
    expect(g.dy).toBe(-60);
  });

  it('clamps pan so the image still covers the square', () => {
    const g = computeAvatarDrawGeometry(100, 100, 100, 2, { x: 500, y: -500 });
    expect(g.dx).toBe(0);
    expect(g.dy).toBe(-100);
  });

  it('normalizes the fallback error message', () => {
    expect(getAuthErrorMessage(new Error('boom'), 'fallback')).toBeTruthy();
    expect(getAuthErrorMessage(null, 'fallback')).toBe('fallback');
  });
});
