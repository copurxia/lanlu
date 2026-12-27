import { test, expect } from '../support/test';
import { readState } from '../support/state';

const SOURCE_PLUGIN = 'lanlu-virtual-source';
const SOURCE_PLUGIN_ALT = 'lanlu-virtual-source-alt';

async function fetchSourceLibraryItem(page: import('@playwright/test').Page, baseURL: string, sourceId: string) {
  const response = await page.request.get(baseURL + '/api/source-library?source_id=' + encodeURIComponent(sourceId));
  if (!response.ok()) return null;
  const payload = await response.json();
  const items = Array.isArray(payload?.data) ? payload.data : [];
  return items[0] ?? null;
}

async function removeSourceLibraryItem(page: import('@playwright/test').Page, baseURL: string, sourceId: string) {
  await page.request.delete(baseURL + '/api/source-library?source_id=' + encodeURIComponent(sourceId));
}

test('在线源加载虚拟插件首页并支持分页与 URL 状态', async ({ page }) => {
  await page.goto('/source?plugin=' + SOURCE_PLUGIN);
  await expect(page.getByRole('heading', { name: '在线源', exact: true }).first()).toBeVisible();
  await expect(page.getByRole('combobox').first()).toContainText('虚拟在线源 · 星海书库');

  await expect(page.getByText('星海航路 · 在线精选').first()).toBeVisible();
  await expect(page.getByText('猫咪咖啡馆 · 在线精选').first()).toBeVisible();
  await expect(page.getByText('月光图书馆 · 在线精选').first()).toBeVisible();
  await expect(page.getByText('夜樱物语 · 在线精选').first()).toBeVisible();
  await expect(page).toHaveURL(new RegExp('plugin=' + SOURCE_PLUGIN));
  await expect(page.getByText('第 1 页')).toBeVisible();

  const prev = page.getByRole('button', { name: '上一页' });
  const next = page.getByRole('button', { name: '下一页' });
  await expect(prev).toBeDisabled();
  await expect(next).toBeEnabled();

  await next.click();
  await expect(page.getByText('纸上梦境 · 在线画集').first()).toBeVisible();
  await expect(page.getByText('夜樱物语 第二夜 · 在线精选').first()).toBeVisible();
  await expect(page.getByText('第 2 页')).toBeVisible();
  await expect(page).toHaveURL(/page=2/);
  await expect(prev).toBeEnabled();
  await expect(next).toBeDisabled();

  await prev.click();
  await expect(page.getByText('星海航路 · 在线精选').first()).toBeVisible();
  await expect(page.getByText('第 1 页')).toBeVisible();
  await expect(page).not.toHaveURL(/page=2/);
});

test('在线源搜索、筛选与刷新交互会同步 URL 并绕过缓存', async ({ page }) => {
  const searchRequests: string[] = [];
  const homeRequests: string[] = [];
  page.on('request', (request) => {
    const url = request.url();
    if (url.includes('/api/admin/source-plugins/' + SOURCE_PLUGIN + '/action/source_search')) {
      searchRequests.push(request.postData() || '');
    }
    if (url.includes('/api/admin/source-plugins/' + SOURCE_PLUGIN + '/action/source_home')) {
      homeRequests.push(request.postData() || '');
    }
  });

  await page.goto('/source?plugin=' + SOURCE_PLUGIN);
  await expect(page.getByText('星海航路 · 在线精选').first()).toBeVisible();

  // 动态筛选：类型 tabs、标签 multi-select、排序 select、精选 toggle。
  await page.getByRole('button', { name: '画集', exact: true }).click();
  await expect(page).toHaveURL(/f_type=artbook/);
  await expect.poll(() => homeRequests.some((body) => body.includes('"type":"artbook"'))).toBe(true);

  await page.getByRole('button', { name: '奇幻', exact: true }).click();
  await expect(page).toHaveURL(/f_tag=fantasy/);
  await expect.poll(() => homeRequests.some((body) => body.includes('"tag":"fantasy"'))).toBe(true);

  const sortSelect = page.getByRole('combobox').nth(1);
  await sortSelect.click();
  await page.getByRole('option', { name: '热门', exact: true }).click();
  await expect(page).toHaveURL(/f_sort_by=hot/);
  await expect.poll(() => homeRequests.some((body) => body.includes('"sort_by":"hot"'))).toBe(true);

  await page.getByRole('button', { name: '仅看精选', exact: true }).click();
  await expect(page).toHaveURL(/f_featured=1/);
  await expect.poll(() => homeRequests.some((body) => body.includes('"featured":"1"'))).toBe(true);
  await expect(page.getByText('星海航路 · 在线精选').first()).toBeVisible();

  // 刷新页面后筛选条件从 URL 恢复，刷新按钮绕过缓存时带上恢复后的筛选参数。
  await page.reload();
  await expect(page.getByText('星海航路 · 在线精选').first()).toBeVisible();
  await expect(page).toHaveURL(/f_type=artbook/);
  await expect(page).toHaveURL(/f_tag=fantasy/);
  await expect(page).toHaveURL(/f_sort_by=hot/);
  await expect(page).toHaveURL(/f_featured=1/);
  await expect(page.getByRole('combobox').nth(1)).toContainText('热门');
  const homeCountBeforeRefresh = homeRequests.length;
  await page.getByRole('button', { name: '刷新', exact: true }).click();
  await expect.poll(() => homeRequests.length).toBeGreaterThan(homeCountBeforeRefresh);
  await expect.poll(() => homeRequests[homeRequests.length - 1]).toContain('"type":"artbook"');
  await expect.poll(() => homeRequests[homeRequests.length - 1]).toContain('"featured":"1"');

  // 关键词搜索（Enter 提交），结果与 URL 同步。
  const sourceInput = page.getByPlaceholder('搜索在线归档...');
  await sourceInput.fill('猫');
  await sourceInput.press('Enter');
  await expect(page.getByText('猫咪咖啡馆 · 在线精选').first()).toBeVisible();
  await expect(page.getByText('星海航路 · 在线精选')).toHaveCount(0);
  await expect(page).toHaveURL(/q=%E7%8C%AB/);
  await expect.poll(() => searchRequests.some((body) => body.includes('猫'))).toBe(true);
  const searchCountBeforeRefresh = searchRequests.length;

  // 刷新按钮必须绕过客户端缓存重新请求插件。
  await page.getByRole('button', { name: '刷新', exact: true }).click();
  await expect.poll(() => searchRequests.length).toBeGreaterThan(searchCountBeforeRefresh);
  await expect(page.getByText('猫咪咖啡馆 · 在线精选').first()).toBeVisible();

  // 清空关键词后点击搜索应回到首页列表，而不是停留在旧搜索结果。
  await sourceInput.fill('');
  await page.getByRole('button', { name: '搜索', exact: true }).last().click();
  await expect(page.getByText('星海航路 · 在线精选').first()).toBeVisible();
  await expect(page).not.toHaveURL(/q=/);
});

test('在线源支持切换插件并重置搜索与筛选状态', async ({ page }) => {
  await page.goto('/source?plugin=' + SOURCE_PLUGIN);
  await expect(page.getByText('星海航路 · 在线精选').first()).toBeVisible();

  const sourceInput = page.getByPlaceholder('搜索在线归档...');
  await sourceInput.fill('猫');
  await sourceInput.press('Enter');
  await expect(page.getByText('猫咪咖啡馆 · 在线精选').first()).toBeVisible();
  await page.getByRole('button', { name: '画集', exact: true }).click();
  await expect(page).toHaveURL(/f_type=artbook/);

  const pluginSelect = page.getByRole('combobox').first();
  await pluginSelect.click();
  await page.getByRole('option', { name: '虚拟在线源 · 深夜书屋', exact: true }).click();

  await expect(pluginSelect).toContainText('虚拟在线源 · 深夜书屋');
  await expect(page).toHaveURL(new RegExp('plugin=' + SOURCE_PLUGIN_ALT));
  await expect(page).not.toHaveURL(/q=/);
  await expect(page).not.toHaveURL(/f_type=/);
  await expect(sourceInput).toHaveValue('');
  await expect(page.getByText('夜樱物语 · 深夜特辑').first()).toBeVisible();
  await expect(page.getByText('纸上梦境 · 深夜画集').first()).toBeVisible();

  // 深链指定不存在的插件时回退到可用插件，不保留非法插件参数。
  await page.goto('/source?plugin=not-exists');
  await expect(page.getByRole('combobox').first()).toContainText('虚拟在线源');
  await expect(page).not.toHaveURL(/plugin=not-exists/);
  await expect(page).toHaveURL(/plugin=lanlu-virtual-source/);
});

test('在线源支持多选、取消选择并批量添加到分类', async ({ page }) => {
  const { baseURL, category } = readState();
  const addedSourceIds = [
    'source:' + SOURCE_PLUGIN + ':virtual-star',
    'source:' + SOURCE_PLUGIN + ':virtual-cat',
  ];
  const cardFor = (title: string) =>
    page.getByText(title).first().locator('xpath=ancestor::div[contains(@class, "group")][1]');

  try {
    for (const sourceId of addedSourceIds) {
      await removeSourceLibraryItem(page, baseURL, sourceId);
    }

    await page.goto('/source?plugin=' + SOURCE_PLUGIN);
    await expect(page.getByText('星海航路 · 在线精选').first()).toBeVisible();
    await page.getByRole('button', { name: '多选', exact: true }).click();
    await expect(page.getByText('已选 0')).toBeVisible();

    await cardFor('星海航路 · 在线精选').getByRole('button', { name: '选择', exact: true }).click();
    await cardFor('猫咪咖啡馆 · 在线精选').getByRole('button', { name: '选择', exact: true }).click();
    await expect(page.getByText('已选 2')).toBeVisible();

    await cardFor('猫咪咖啡馆 · 在线精选').getByRole('button', { name: '取消选择', exact: true }).click();
    await expect(page.getByText('已选 1')).toBeVisible();
    await cardFor('猫咪咖啡馆 · 在线精选').getByRole('button', { name: '选择', exact: true }).click();
    await expect(page.getByText('已选 2')).toBeVisible();

    const toolbar = page.locator('div.fixed.bottom-6');
    await toolbar.getByRole('button', { name: '添加到分类', exact: true }).click();
    const dialog = page.getByRole('dialog').filter({ hasText: '批量添加到分类' }).first();
    await expect(dialog).toBeVisible();
    await expect(dialog.getByText(/将选中的 2 个在线条目添加到现有分类/)).toBeVisible();

    await dialog.getByRole('combobox').click();
    await page.getByRole('option', { name: category.name, exact: true }).click();
    await dialog.getByRole('button', { name: '确认添加', exact: true }).click();
    await expect(page.getByText('已添加 2 个在线条目到分类').first()).toBeVisible();
    await expect(dialog).toHaveCount(0);
    await expect(page.getByRole('button', { name: '多选', exact: true })).toBeVisible();

    for (const sourceId of addedSourceIds) {
      await expect
        .poll(async () => (await fetchSourceLibraryItem(page, baseURL, sourceId))?.category_id)
        .toBe(Number(category.id));
    }
  } finally {
    for (const sourceId of addedSourceIds) {
      await removeSourceLibraryItem(page, baseURL, sourceId);
    }
  }
});

test('在线源多选全部条目可批量添加到分类并显示数量提示', async ({ page }) => {
  const { baseURL, category } = readState();
  const addedSourceIds = [
    'source:' + SOURCE_PLUGIN + ':virtual-star',
    'source:' + SOURCE_PLUGIN + ':virtual-cat',
    'source:' + SOURCE_PLUGIN + ':virtual-moon',
    'source:' + SOURCE_PLUGIN + ':virtual-sakura',
  ];

  try {
    for (const sourceId of addedSourceIds) {
      await removeSourceLibraryItem(page, baseURL, sourceId);
    }

    await page.goto('/source?plugin=' + SOURCE_PLUGIN);
    await expect(page.getByText('星海航路 · 在线精选').first()).toBeVisible();
    await page.getByRole('button', { name: '多选', exact: true }).click();
    await page.getByRole('button', { name: '全选', exact: true }).click();
    await expect(page.getByText('已选 4')).toBeVisible();

    const toolbar = page.locator('div.fixed.bottom-6');
    await toolbar.getByRole('button', { name: '添加到分类', exact: true }).click();
    const dialog = page.getByRole('dialog').filter({ hasText: '批量添加到分类' }).first();
    await expect(dialog).toBeVisible();
    await expect(dialog.getByText(/将选中的 4 个在线条目添加到现有分类/)).toBeVisible();

    await dialog.getByRole('combobox').click();
    await page.getByRole('option', { name: category.name, exact: true }).click();
    await dialog.getByRole('button', { name: '确认添加', exact: true }).click();
    await expect(page.getByText('已添加 4 个在线条目到分类').first()).toBeVisible();
    await expect(dialog).toHaveCount(0);

    for (const sourceId of addedSourceIds) {
      await expect
        .poll(async () => (await fetchSourceLibraryItem(page, baseURL, sourceId))?.category_id)
        .toBe(Number(category.id));
    }
  } finally {
    for (const sourceId of addedSourceIds) {
      await removeSourceLibraryItem(page, baseURL, sourceId);
    }
  }
});

test('在线源单条条目可加入分类', async ({ page }) => {
  const { baseURL, category } = readState();
  const sourceId = 'source:' + SOURCE_PLUGIN + ':virtual-moon';

  try {
    await removeSourceLibraryItem(page, baseURL, sourceId);
    await page.goto('/source?plugin=' + SOURCE_PLUGIN);
    await expect(page.getByText('月光图书馆 · 在线精选').first()).toBeVisible();

    const cardTitle = page.getByText('月光图书馆 · 在线精选').first();
    const card = cardTitle.locator('xpath=ancestor::div[contains(@class, "group")][1]');
    await card.hover();
    await card.getByRole('button', { name: '添加到分类', exact: true }).click();

    const dialog = page.getByRole('dialog').filter({ hasText: '将 "月光图书馆 · 在线精选" 添加到现有分类' }).first();
    await expect(dialog).toBeVisible();
    if (!(await dialog.getByRole('combobox').textContent())?.includes(category.name)) {
      await dialog.getByRole('combobox').click();
      await page.getByRole('option', { name: category.name, exact: true }).click();
    }
    await dialog.getByRole('button', { name: '确认添加', exact: true }).click();
    await expect(page.getByText('"月光图书馆 · 在线精选" 已添加到分类').first()).toBeVisible();
    await expect.poll(async () => (await fetchSourceLibraryItem(page, baseURL, sourceId))?.category_id).toBe(Number(category.id));
  } finally {
    await removeSourceLibraryItem(page, baseURL, sourceId);
  }
});

test('在线源加载失败时展示错误态并可重试恢复', async ({ page }) => {
  const { baseURL } = readState();
  const setEnabled = async (enabled: boolean) => {
    const response = await page.request.put(
      baseURL + '/api/admin/plugins/' + SOURCE_PLUGIN + '/enabled',
      { data: { enabled } },
    );
    expect(response.ok()).toBeTruthy();
  };

  await setEnabled(true);
  await page.goto('/source?plugin=' + SOURCE_PLUGIN);
  await expect(page.getByText('星海航路 · 在线精选').first()).toBeVisible();

  try {
    await setEnabled(false);
    await page.getByRole('button', { name: '刷新', exact: true }).click();
    await expect(page.getByText('加载在线源内容失败，请稍后重试').first()).toBeVisible();
    await expect(page.getByText('星海航路 · 在线精选')).toHaveCount(0);

    const retry = page.getByRole('button', { name: '重试', exact: true });
    await expect(retry).toBeVisible();
    await setEnabled(true);
    await retry.click();
    await expect(page.getByText('星海航路 · 在线精选').first()).toBeVisible();
    await expect(page.getByText('加载在线源内容失败，请稍后重试')).toHaveCount(0);
  } finally {
    await setEnabled(true);
  }
});

test('在线源在无可用插件时展示空态', async ({ page }) => {
  const { baseURL } = readState();
  const setEnabled = async (namespace: string, enabled: boolean) => {
    const response = await page.request.put(
      baseURL + '/api/admin/plugins/' + namespace + '/enabled',
      { data: { enabled } },
    );
    expect(response.ok()).toBeTruthy();
  };

  await setEnabled(SOURCE_PLUGIN, false);
  await setEnabled(SOURCE_PLUGIN_ALT, false);
  try {
    await page.goto('/source');
    await expect(page.getByRole('heading', { name: '在线源', exact: true }).first()).toBeVisible();
    await expect(page.getByText('请选择在线源插件并搜索').first()).toBeVisible();
    await expect(page.getByRole('button', { name: '搜索', exact: true }).last()).toBeDisabled();
    await page.getByPlaceholder('搜索在线归档...').fill('test');
    await expect(page.getByText('请选择在线源插件并搜索').first()).toBeVisible();
  } finally {
    await setEnabled(SOURCE_PLUGIN, true);
    await setEnabled(SOURCE_PLUGIN_ALT, true);
  }
});
