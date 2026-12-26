import { test, expect } from '../support/test';
import { readState } from '../support/state';

test('首页展示种子档案、合集与分类', async ({ page }) => {
  const { archives, category, tankoubon } = readState();
  await page.goto('/');
  await expect(page.getByAltText(archives.hiddenGarden.title).first()).toBeVisible();
  await expect(page.getByText(tankoubon.name).first()).toBeVisible();
  await expect(page.getByText(category.name).first()).toBeVisible();
});

test('点击首页档案卡片进入阅读器', async ({ page }) => {
  const { archives } = readState();
  await page.goto('/');
  await page.getByAltText(archives.hiddenGarden.title).first().click();
  await expect(page).toHaveURL(new RegExp(`/reader\\?id=${archives.hiddenGarden.id}`));
});

test('头部图标按钮具备可访问名称且源插件列表只请求一次', async ({ page }) => {
  const { admin } = readState();
  const pluginRequests: string[] = [];
  page.on('request', (request) => {
    if (request.url().includes('/api/admin/source-plugins')) pluginRequests.push(request.url());
  });

  await page.goto('/');
  await expect(page.getByAltText(readState().archives.hiddenGarden.title).first()).toBeVisible();
  await page.waitForTimeout(400);

  await expect(page.getByRole('button', { name: admin.username, exact: true }).first()).toBeVisible();
  const unnamedButtons = await page.locator('header button').evaluateAll((buttons) =>
    buttons
      .filter((button) => (button as HTMLElement).getClientRects().length > 0)
      .filter((button) => {
        const text = (button.textContent || '').trim();
        const aria = button.getAttribute('aria-label') || '';
        const title = button.getAttribute('title') || '';
        return !text && !aria && !title;
      })
      .map((button) => button.outerHTML.slice(0, 160)),
  );
  expect(unnamedButtons).toEqual([]);
  expect(pluginRequests).toHaveLength(1);
});
