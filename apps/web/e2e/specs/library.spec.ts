import { test, expect } from '../support/test';
import { readState } from '../support/state';

test('书架展示收藏与阅读历史', async ({ page }) => {
  const { archives, tankoubon } = readState();
  await page.goto('/library');
  await expect(page.getByText('共 1 个收藏')).toBeVisible();
  await expect(page.getByRole('button', { name: tankoubon.name })).toBeVisible();
  await page.getByRole('tab', { name: /阅读历史/ }).click();
  await expect(page.getByText(archives.hiddenGarden.title).first()).toBeVisible();
});
