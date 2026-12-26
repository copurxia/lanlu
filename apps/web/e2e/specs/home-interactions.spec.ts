import { test, expect } from '../support/test';
import { readState } from '../support/state';

test('首页视图菜单可直接选择全部视图并持久化', async ({ page }) => {
  const { archives } = readState();
  await page.goto('/');
  await expect(page.getByAltText(archives.hiddenGarden.title).first()).toBeVisible();

  const viewButton = () => page.getByRole('button', { name: /^切换视图 · / }).first();
  await expect(viewButton()).toHaveAttribute('aria-label', '切换视图 · 分类横向');

  await page.waitForLoadState('networkidle');
  const searchRequests: string[] = [];
  page.on('request', (request) => {
    if (request.url().includes('/api/search')) searchRequests.push(request.url());
  });

  await viewButton().click();
  const menu = page.getByRole('menu');
  await expect(menu).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(menu).toHaveCount(0);
  await expect(viewButton()).toHaveAttribute('aria-label', '切换视图 · 分类横向');

  await viewButton().click();
  await expect(menu).toBeVisible();
  await expect(menu.getByRole('menuitemradio', { name: '分类横向', exact: true })).toHaveAttribute(
    'aria-checked',
    'true',
  );
  await expect(menu.getByRole('menuitemradio', { name: '瀑布流', exact: true })).toHaveAttribute(
    'aria-checked',
    'false',
  );
  await menu.getByRole('menuitemradio', { name: '瀑布流', exact: true }).click();
  await expect(menu).toHaveCount(0);
  await expect(viewButton()).toHaveAttribute('aria-label', '切换视图 · 瀑布流');
  expect(await page.evaluate(() => localStorage.getItem('home_view_mode'))).toBe('masonry');

  const modes = [
    { label: '列表', mode: 'list' },
    { label: '推文', mode: 'tweet' },
    { label: '频道', mode: 'channel' },
    { label: '分类横向', mode: 'category-rows' },
    { label: '瀑布流', mode: 'masonry' },
  ];
  for (const item of modes) {
    await viewButton().click();
    await page
      .getByRole('menu')
      .getByRole('menuitemradio', { name: item.label, exact: true })
      .click();
    await expect(page.getByRole('menu')).toHaveCount(0);
    await expect(viewButton()).toHaveAttribute('aria-label', `切换视图 · ${item.label}`);
    expect(await page.evaluate(() => localStorage.getItem('home_view_mode'))).toBe(item.mode);
  }

  // 菜单项可通过键盘激活。
  await viewButton().click();
  const listOption = page
    .getByRole('menu')
    .getByRole('menuitemradio', { name: '列表', exact: true });
  await listOption.focus();
  await expect(listOption).toBeFocused();
  await page.keyboard.press('Enter');
  await expect(page.getByRole('menu')).toHaveCount(0);
  await expect(viewButton()).toHaveAttribute('aria-label', '切换视图 · 列表');
  expect(await page.evaluate(() => localStorage.getItem('home_view_mode'))).toBe('list');

  await viewButton().click();
  await page.getByRole('menu').getByRole('menuitemradio', { name: '瀑布流', exact: true }).click();
  await expect(viewButton()).toHaveAttribute('aria-label', '切换视图 · 瀑布流');

  // 首次进入信息流视图时拉取一次；后续纯视图切换复用已加载数据，
  // 不重复请求信息流或分类行聚合接口。
  const feedRequests = searchRequests.filter((url) => url.includes('pageSize=20'));
  const categoryRowRequests = searchRequests.filter((url) => url.includes('aggregate_by=category'));
  expect(feedRequests).toHaveLength(1);
  expect(categoryRowRequests).toHaveLength(0);

  await page.reload();
  await expect(viewButton()).toHaveAttribute('aria-label', '切换视图 · 瀑布流');
});

test('高级筛选对话框可切换条件、应用并重置', async ({ page }) => {
  const { archives } = readState();
  await page.goto('/');
  await expect(page.getByAltText(archives.hiddenGarden.title).first()).toBeVisible();

  await page.getByRole('button', { name: '筛选', exact: true }).first().click();
  const dialog = page.getByRole('dialog').filter({ hasText: '高级筛选' }).first();
  await expect(dialog).toBeVisible();

  const favoriteSwitch = dialog.locator('#favoriteonly');
  await expect(favoriteSwitch).toBeVisible();
  await favoriteSwitch.click();
  await dialog.getByRole('button', { name: '筛选', exact: true }).click();

  await expect(dialog).toHaveCount(0);
  await expect(page).toHaveURL(/favoriteonly=true/);

  await page.getByRole('button', { name: '筛选', exact: true }).first().click();
  const reopenDialog = page.getByRole('dialog').filter({ hasText: '高级筛选' }).first();
  await expect(reopenDialog).toBeVisible();
  await reopenDialog.getByRole('button', { name: '重置', exact: true }).click();

  await expect(reopenDialog).toHaveCount(0);
  await expect(page).not.toHaveURL(/favoriteonly=true/);
});

test('随便看看跳转到推荐档案阅读器', async ({ page }) => {
  const { archives } = readState();
  await page.goto('/');
  await expect(page.getByAltText(archives.hiddenGarden.title).first()).toBeVisible();

  await page.getByRole('button', { name: '随便看看', exact: true }).first().click();
  await expect.poll(() => page.url(), { timeout: 15_000 }).toMatch(/\/(reader|archive)\?id=/);

  if (page.url().includes('/reader')) {
    await expect(page.getByRole('button', { name: '设置', exact: true }).first()).toBeVisible();
  } else {
    await expect(page.getByRole('link', { name: /开始阅读/ }).first()).toBeVisible();
  }
});

test('语言切换在中英文之间生效并持久化', async ({ page }) => {
  const { archives } = readState();
  await page.goto('/');
  await expect(page.getByAltText(archives.hiddenGarden.title).first()).toBeVisible();

  await page.getByRole('button', { name: '切换到英文', exact: true }).first().click();
  await expect(page.getByRole('button', { name: 'Switch to Chinese', exact: true }).first()).toBeVisible();
  await expect(page.getByRole('button', { name: 'Random', exact: true }).first()).toBeVisible();
  await expect(page.getByRole('button', { name: 'Filter', exact: true }).first()).toBeVisible();

  await page.reload();
  await expect(page.getByRole('button', { name: 'Switch to Chinese', exact: true }).first()).toBeVisible();

  await page.getByRole('button', { name: 'Switch to Chinese', exact: true }).first().click();
  await expect(page.getByRole('button', { name: '切换到英文', exact: true }).first()).toBeVisible();
});

test('用户菜单可导航设置、书架并打开上传抽屉', async ({ page }) => {
  const { admin, archives } = readState();
  await page.goto('/');
  await expect(page.getByAltText(archives.hiddenGarden.title).first()).toBeVisible();

  const openMenu = async () => {
    await page.getByRole('button', { name: admin.username, exact: true }).first().click();
    await expect(page.getByRole('menuitem', { name: '设置' })).toBeVisible();
  };

  await openMenu();
  await page.getByRole('menuitem', { name: '设置' }).click();
  await expect(page).toHaveURL(/\/settings$/);

  await page.goto('/');
  await openMenu();
  await page.getByRole('menuitem', { name: '书架' }).click();
  await expect(page).toHaveURL(/\/library/);

  await page.goto('/');
  await openMenu();
  await page.getByRole('menuitem', { name: '上传档案' }).click();
  const drawer = page.getByRole('dialog').filter({ hasText: '上传档案' }).first();
  await expect(drawer).toBeVisible();
  await page.keyboard.press('Escape');
  await expect(drawer).toHaveCount(0);
});

