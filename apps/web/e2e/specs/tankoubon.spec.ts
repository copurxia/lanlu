import { test, expect } from '../support/test';
import { readState } from '../support/state';

test('合集页面展示标题与成员档案', async ({ page }) => {
  const { tankoubon, archives } = readState();
  await page.goto(`/tankoubon?id=${tankoubon.id}`);
  await expect(page.getByText(tankoubon.name).first()).toBeVisible();
  await expect(page.getByText(archives.moonlight.title).first()).toBeVisible();
  await expect(page.getByText(archives.starAtlas.title).first()).toBeVisible();
});
