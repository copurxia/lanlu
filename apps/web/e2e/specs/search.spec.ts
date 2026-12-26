import { test, expect } from '../support/test';
import { readState } from '../support/state';

test('通过搜索框按关键词过滤档案', async ({ page }) => {
  const { archives } = readState();
  await page.goto('/');
  const searchInput = page.getByRole('textbox', { name: '搜索归档...' });
  await searchInput.fill('Hidden_Garden');
  await searchInput.press('Enter');
  await expect(page).toHaveURL(/\?q=Hidden_Garden|&q=Hidden_Garden/);
  await expect(page.getByAltText(archives.hiddenGarden.title).first()).toBeVisible();
  await expect(page.getByAltText(archives.moonlight.title)).toHaveCount(0);
  await expect(page.getByAltText(archives.starAtlas.title)).toHaveCount(0);
});

test('无匹配结果时展示空态', async ({ page }) => {
  await page.goto('/?q=no_such_archive_zzz');
  await expect(page.getByText('没有找到匹配的档案').first()).toBeVisible();
});
