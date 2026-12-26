import { test, expect } from '../support/test';
import { readState } from '../support/state';

test('阅读器侧边栏可切换缩略图、列表、文件树并跳转页面', async ({ page }) => {
  const { archives } = readState();
  const archive = archives.moonlight;

  await page.goto('/reader?id=' + archive.id + '&page=1');
  await expect(page.getByAltText('页面 1').first()).toBeVisible();

  const navButton = page.getByRole('button', { name: '导航', exact: true }).first();
  await navButton.click();
  const listTab = page.getByRole('button', { name: '列表', exact: true }).first();
  await expect(listTab).toBeVisible();
  await listTab.click();

  const pageFourItem = page.locator('[data-sidebar-item-index="3"]').first();
  await expect(pageFourItem).toBeVisible();
  await pageFourItem.click();
  await expect(page.getByText('4/' + archive.pageCount).first()).toBeVisible();
  await expect(page.getByAltText('页面 4').first()).toBeVisible();

  const treeTab = page.getByRole('button', { name: '文件树', exact: true }).first();
  await treeTab.click();
  const firstFile = page.locator('[data-file-tree-page-index="0"]').first();
  await expect(firstFile).toBeVisible();
  await page.locator('[data-file-tree-page-index="1"]').first().click();
  await expect(page.getByText('2/' + archive.pageCount).first()).toBeVisible();

  const thumbnailTab = page.getByRole('button', { name: '缩略图', exact: true }).first();
  await thumbnailTab.click();
  await expect(page.locator('[data-sidebar-item-index="0"]').first()).toBeVisible();

  await navButton.click();
  await expect(page.locator('[data-sidebar-item-index="0"]').first()).toBeHidden();
});

test('阅读模式在四种模式之间循环并持久化到本地存储', async ({ page }) => {
  const { archives } = readState();
  const archive = archives.moonlight;

  await page.goto('/reader?id=' + archive.id + '&page=1');
  await expect(page.getByAltText('页面 1').first()).toBeVisible();
  const modeButton = () =>
    page.getByRole('button', { name: /^(从左到右|从右到左|从上到下|条漫)$/ }).first();

  await expect(modeButton()).toHaveAttribute('aria-label', '从左到右');
  await modeButton().click();
  await expect(modeButton()).toHaveAttribute('aria-label', '从右到左');
  await expect
    .poll(() =>
      page.evaluate(() => JSON.parse(localStorage.getItem('reader-reading-mode') || 'null')),
    )
    .toBe('single-rtl');

  await page.reload();
  await expect(page.getByAltText('页面 1').first()).toBeVisible();
  await expect(modeButton()).toHaveAttribute('aria-label', '从右到左');

  await modeButton().click();
  await expect(modeButton()).toHaveAttribute('aria-label', '从上到下');
  await modeButton().click();
  await expect(modeButton()).toHaveAttribute('aria-label', '条漫');
  await modeButton().click();
  await expect(modeButton()).toHaveAttribute('aria-label', '从左到右');
  await expect(page.getByAltText('页面 1').first()).toBeVisible();
});

test('阅读器设置面板可切换开关并用按钮或键盘缩放', async ({ page }) => {
  const { archives } = readState();
  const archive = archives.moonlight;

  await page.goto('/reader?id=' + archive.id + '&page=1');
  await expect(page.getByAltText('页面 1').first()).toBeVisible();

  const openSettings = async () => {
    await page.getByRole('button', { name: '设置', exact: true }).first().click();
    const sheet = page.getByRole('dialog').first();
    await expect(sheet).toBeVisible();
    return sheet;
  };
  const closeSettings = async (sheet: import('@playwright/test').Locator) => {
    await sheet.getByRole('button', { name: '关闭', exact: true }).last().click();
    await expect(page.getByRole('dialog')).toHaveCount(0);
  };

  let sheet = await openSettings();
  for (const label of ['双页模式', '自动隐藏', '点击翻页', '双击放大']) {
    const button = sheet.getByRole('button', { name: label, exact: true });
    await expect(button).toHaveAttribute('aria-pressed', 'false');
    await button.click();
    await expect(button).toHaveAttribute('aria-pressed', 'true');
    await button.click();
    await expect(button).toHaveAttribute('aria-pressed', 'false');
  }

  await expect(sheet.getByText('100%', { exact: true }).first()).toBeVisible();
  await sheet.getByRole('button', { name: '放大', exact: true }).click();
  await expect(sheet.getByText('125%', { exact: true }).first()).toBeVisible();
  await sheet.getByRole('button', { name: '缩小', exact: true }).click();
  await expect(sheet.getByText('100%', { exact: true }).first()).toBeVisible();
  await sheet.getByRole('button', { name: '放大', exact: true }).click();
  await sheet.getByRole('button', { name: '重置缩放', exact: true }).click();
  await expect(sheet.getByText('100%', { exact: true }).first()).toBeVisible();
  await closeSettings(sheet);

  await page.keyboard.press('+');
  sheet = await openSettings();
  await expect(sheet.getByText('125%', { exact: true }).first()).toBeVisible();
  await closeSettings(sheet);

  await page.keyboard.press('0');
  sheet = await openSettings();
  await expect(sheet.getByText('100%', { exact: true }).first()).toBeVisible();
  await closeSettings(sheet);
});

test('阅读器开关设置刷新后保持并可恢复', async ({ page }) => {
  const { archives } = readState();
  const archive = archives.moonlight;

  await page.goto('/reader?id=' + archive.id + '&page=1');
  await expect(page.getByAltText('页面 1').first()).toBeVisible();

  const openSettings = async () => {
    await page.getByRole('button', { name: '设置', exact: true }).first().click();
    const sheet = page.getByRole('dialog').first();
    await expect(sheet).toBeVisible();
    return sheet;
  };
  const closeSettings = async (sheet: import('@playwright/test').Locator) => {
    await sheet.getByRole('button', { name: '关闭', exact: true }).last().click();
    await expect(page.getByRole('dialog')).toHaveCount(0);
  };

  let sheet = await openSettings();
  const autoHide = sheet.getByRole('button', { name: '自动隐藏', exact: true });
  await expect(autoHide).toHaveAttribute('aria-pressed', 'false');
  await autoHide.click();
  await expect(autoHide).toHaveAttribute('aria-pressed', 'true');
  await closeSettings(sheet);

  await page.reload();
  await expect(page.getByAltText('页面 1').first()).toBeVisible();
  sheet = await openSettings();
  await expect(sheet.getByRole('button', { name: '自动隐藏', exact: true })).toHaveAttribute(
    'aria-pressed',
    'true',
  );
  await sheet.getByRole('button', { name: '自动隐藏', exact: true }).click();
  await expect(sheet.getByRole('button', { name: '自动隐藏', exact: true })).toHaveAttribute(
    'aria-pressed',
    'false',
  );
  await closeSettings(sheet);
});

test('阅读器内可收藏当前档案并同步服务端状态', async ({ page }) => {
  const { archives, baseURL } = readState();
  const archive = archives.hiddenGarden;
  const metadataUrl = baseURL + '/api/archives/' + archive.id + '/metadata';
  const favoriteUrl = baseURL + '/api/archives/' + archive.id + '/favorite';

  const initialResponse = await page.request.get(metadataUrl);
  expect(initialResponse.ok()).toBeTruthy();
  const initial = await initialResponse.json();
  const initialFavorite = Boolean(initial.isfavorite);
  if (initialFavorite) {
    const reset = await page.request.delete(favoriteUrl);
    expect(reset.ok()).toBeTruthy();
  }

  await page.goto('/reader?id=' + archive.id + '&page=1');
  await expect(page.getByAltText('页面 1').first()).toBeVisible();

  const favoriteButton = page.getByRole('button', { name: '收藏', exact: true }).first();
  await expect(favoriteButton).toBeVisible();
  await favoriteButton.click();
  await expect
    .poll(async () => {
      const response = await page.request.get(metadataUrl);
      const payload = await response.json();
      return Boolean(payload.isfavorite);
    })
    .toBe(true);
  await expect(page.getByRole('button', { name: '收藏', exact: true })).toHaveCount(0);

  if (initialFavorite) {
    const restore = await page.request.put(favoriteUrl);
    expect(restore.ok()).toBeTruthy();
  } else {
    const restore = await page.request.delete(favoriteUrl);
    expect(restore.ok()).toBeTruthy();
  }
});
