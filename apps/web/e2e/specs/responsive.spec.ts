import { test, expect } from '../support/test';
import { readState } from '../support/state';

test('移动端主要页面不会出现横向溢出', async ({ page }) => {
  await page.setViewportSize({ width: 390, height: 844 });
  const { archives, tankoubon } = readState();
  const routes = [
    '/',
    `/archive?id=${archives.moonlight.id}`,
    `/reader?id=${archives.moonlight.id}&page=1`,
    `/tankoubon?id=${tankoubon.id}`,
    '/library?tab=favorites',
    '/settings',
    '/settings/categories',
    '/settings/users',
  ];

  for (const route of routes) {
    await page.goto(route);
    await page.waitForTimeout(400);
    const overflow = await page.evaluate(
      () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
    );
    expect(overflow, `horizontal overflow on ${route}`).toBeLessThanOrEqual(2);
  }
});
