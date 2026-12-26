import { test, expect } from '../support/test';
import { readState } from '../support/state';

async function fetchTankoubonMetadata(page: import('@playwright/test').Page, baseURL: string, id: string) {
  const response = await page.request.get(baseURL + '/api/tankoubons/' + id + '/metadata');
  expect(response.ok()).toBeTruthy();
  return response.json();
}

async function fetchArchiveMetadata(
  page: import('@playwright/test').Page,
  baseURL: string,
  archiveId: string,
) {
  const response = await page.request.get(baseURL + '/api/archives/' + archiveId + '/metadata');
  expect(response.ok()).toBeTruthy();
  return response.json();
}

async function archiveIsInTankoubon(
  page: import('@playwright/test').Page,
  baseURL: string,
  archiveId: string,
  tankoubonId: string,
) {
  const response = await page.request.get(baseURL + '/api/archives/' + archiveId + '/tankoubons');
  if (!response.ok()) return false;
  const payload = await response.json();
  const result = payload?.result;
  const list = Array.isArray(result)
    ? result
    : result
      ? [result]
      : Array.isArray(payload?.data)
        ? payload.data
        : [];
  return list.some((item: any) => String(item?.tankoubon_id) === tankoubonId);
}

test('合集支持网格/列表切换、成员筛选与编辑名称简介', async ({ page }) => {
  const { tankoubon, archives, baseURL } = readState();
  const initialMetadata = await fetchTankoubonMetadata(page, baseURL, tankoubon.id);

  await page.goto('/tankoubon?id=' + tankoubon.id);
  await expect(page.getByText(tankoubon.name).first()).toBeVisible();

  const gridButton = page.getByRole('button', { name: '切换为网格视图', exact: true });
  const listButton = page.getByRole('button', { name: '切换为列表视图', exact: true });
  await expect(gridButton).toHaveAttribute('aria-pressed', 'true');
  await listButton.click();
  await expect(listButton).toHaveAttribute('aria-pressed', 'true');
  await gridButton.click();
  await expect(gridButton).toHaveAttribute('aria-pressed', 'true');

  const filterInput = page.getByPlaceholder('在此合集中筛选...');
  await filterInput.fill('Moonlight');
  await expect(page.getByText(archives.moonlight.title).first()).toBeVisible();
  await expect(page.getByText(archives.starAtlas.title)).toHaveCount(0);
  await filterInput.fill('');
  await expect(page.getByText(archives.starAtlas.title).first()).toBeVisible();

  await page.locator('button[title="编辑"]').first().click();
  let dialog = page.getByRole('dialog').last();
  await expect(dialog).toBeVisible();
  await dialog.getByLabel('名称').fill('');
  await expect(dialog.getByRole('button', { name: '保存', exact: true })).toBeDisabled();
  await expect(dialog.getByRole('alert')).toHaveText('请输入合集名称');
  await dialog.getByLabel('名称').fill('E2E Collection Edited');
  await dialog.getByLabel('简介').fill('edited by e2e');
  await dialog.getByRole('button', { name: '保存', exact: true }).click();
  await expect(dialog).toHaveCount(0);
  await expect(page.getByText('E2E Collection Edited').first()).toBeVisible();
  await expect
    .poll(async () => (await fetchTankoubonMetadata(page, baseURL, tankoubon.id)).title)
    .toBe('E2E Collection Edited');
  // 保存合集元数据不能把成员档案的标题等元数据覆盖为空。
  const moonlightAfterEdit = await fetchArchiveMetadata(page, baseURL, archives.moonlight.id);
  expect(moonlightAfterEdit.title).toBe(archives.moonlight.title);
  const starAtlasAfterEdit = await fetchArchiveMetadata(page, baseURL, archives.starAtlas.id);
  expect(starAtlasAfterEdit.title).toBe(archives.starAtlas.title);

  await page.locator('button[title="编辑"]').first().click();
  dialog = page.getByRole('dialog').last();
  await expect(dialog).toBeVisible();
  await dialog.getByLabel('名称').fill(tankoubon.name);
  await dialog.getByLabel('简介').fill(String(initialMetadata.description || ''));
  await dialog.getByRole('button', { name: '保存', exact: true }).click();
  await expect(dialog).toHaveCount(0);
  await expect
    .poll(async () => (await fetchTankoubonMetadata(page, baseURL, tankoubon.id)).title)
    .toBe(tankoubon.name);
});

test('合集可搜索添加档案并通过确认对话框移除成员', async ({ page }) => {
  const { tankoubon, archives, baseURL } = readState();
  const archive = archives.hiddenGarden;

  if (await archiveIsInTankoubon(page, baseURL, archive.id, tankoubon.id)) {
    const cleanup = await page.request.delete(
      baseURL + '/api/tankoubons/' + tankoubon.id + '/' + archive.id,
    );
    expect(cleanup.ok()).toBeTruthy();
  }

  await page.goto('/tankoubon?id=' + tankoubon.id);
  await expect(page.getByText(tankoubon.name).first()).toBeVisible();

  await page.getByRole('button', { name: '添加档案', exact: true }).first().click();
  const dialog = page.getByRole('dialog').filter({ hasText: '添加档案' }).first();
  await expect(dialog).toBeVisible();
  await dialog.getByPlaceholder('搜索档案...').fill('Hidden_Garden');
  await dialog.getByRole('button', { name: '搜索', exact: true }).click();
  await expect(dialog.getByText(archive.title, { exact: true }).first()).toBeVisible();
  await dialog.getByText(archive.title, { exact: true }).first().click();
  const addSelected = dialog.getByRole('button', { name: '添加选中 (1)', exact: true });
  await expect(addSelected).toBeEnabled();
  await addSelected.click();
  await expect(dialog).toHaveCount(0);
  await expect
    .poll(() => archiveIsInTankoubon(page, baseURL, archive.id, tankoubon.id))
    .toBe(true);

  await page.reload();
  await expect(page.getByAltText(archive.title).first()).toBeVisible();

  const memberCard = () =>
    page
      .getByText(archive.title, { exact: true })
      .first()
      .locator('xpath=ancestor::div[.//button[@title="移除"]][1]');

  await memberCard().locator('button[title="移除"]').first().click();
  let confirm = page.getByRole('dialog').filter({ hasText: '从合集中移除' }).first();
  await expect(confirm).toBeVisible();
  await confirm.getByRole('button', { name: '取消', exact: true }).click();
  await expect(confirm).toHaveCount(0);
  expect(await archiveIsInTankoubon(page, baseURL, archive.id, tankoubon.id)).toBe(true);

  await memberCard().locator('button[title="移除"]').first().click();
  confirm = page.getByRole('dialog').filter({ hasText: '从合集中移除' }).first();
  await expect(confirm).toBeVisible();
  await confirm.getByRole('button', { name: '移除', exact: true }).click();
  await expect
    .poll(() => archiveIsInTankoubon(page, baseURL, archive.id, tankoubon.id))
    .toBe(false);
  await expect(page.getByAltText(archive.title)).toHaveCount(0);
  await expect(page.getByText(`已从合集中移除“${archive.title}”`)).toBeVisible();
});

test('合集收藏状态可切换并恢复', async ({ page }) => {
  const { tankoubon, baseURL } = readState();
  const initial = await fetchTankoubonMetadata(page, baseURL, tankoubon.id);
  const initialFavorite = Boolean(initial.isfavorite);

  await page.goto('/tankoubon?id=' + tankoubon.id);
  await expect(page.getByText(tankoubon.name).first()).toBeVisible();

  await page
    .locator('button[title="' + (initialFavorite ? '取消收藏' : '收藏') + '"]')
    .first()
    .click();
  await expect
    .poll(async () => Boolean((await fetchTankoubonMetadata(page, baseURL, tankoubon.id)).isfavorite))
    .toBe(!initialFavorite);

  await page
    .locator('button[title="' + (initialFavorite ? '收藏' : '取消收藏') + '"]')
    .first()
    .click();
  await expect
    .poll(async () => Boolean((await fetchTankoubonMetadata(page, baseURL, tankoubon.id)).isfavorite))
    .toBe(initialFavorite);
});

test('合集成员编辑采用单层弹窗并在取消或保存后返回合集编辑', async ({ page }) => {
  const { tankoubon, archives, baseURL } = readState();
  const archive = archives.moonlight;
  const initialMetadata = await fetchArchiveMetadata(page, baseURL, archive.id);

  await page.goto('/tankoubon?id=' + tankoubon.id);
  await expect(page.getByText(tankoubon.name).first()).toBeVisible();
  await page.locator('button[title="编辑"]').first().click();

  let dialog = page.getByRole('dialog').filter({ has: page.getByLabel('名称') }).first();
  await expect(dialog).toBeVisible();
  await expect(page.getByRole('dialog')).toHaveCount(1);

  await dialog.getByLabel('名称').fill('E2E Collection Pending');
  await dialog.getByRole('button', { name: `编辑 ${archive.title}`, exact: true }).click();
  await expect(dialog).toHaveCount(0);

  let memberDialog = page.getByRole('dialog').filter({ has: page.getByLabel('标题') }).first();
  await expect(memberDialog).toBeVisible();
  await expect(page.getByRole('dialog')).toHaveCount(1);
  await expect(memberDialog.getByLabel('标题')).toHaveValue(archive.title);

  await memberDialog.getByRole('button', { name: '取消', exact: true }).click();
  dialog = page.getByRole('dialog').filter({ has: page.getByLabel('名称') }).first();
  await expect(dialog).toBeVisible();
  await expect(page.getByRole('dialog')).toHaveCount(1);
  await expect(dialog.getByLabel('名称')).toHaveValue('E2E Collection Pending');
  await dialog.getByLabel('名称').fill(tankoubon.name);

  await dialog.getByRole('button', { name: `编辑 ${archive.title}`, exact: true }).click();
  memberDialog = page.getByRole('dialog').filter({ has: page.getByLabel('标题') }).first();
  await expect(memberDialog).toBeVisible();
  const editedTitle = 'Moonlight_Edited_By_E2E';
  await memberDialog.getByLabel('标题').fill(editedTitle);
  await memberDialog.getByRole('button', { name: '保存', exact: true }).click();
  await expect
    .poll(async () => (await fetchArchiveMetadata(page, baseURL, archive.id)).title)
    .toBe(editedTitle);

  dialog = page.getByRole('dialog').filter({ has: page.getByLabel('名称') }).first();
  await expect(dialog).toBeVisible();
  await expect(page.getByRole('dialog')).toHaveCount(1);
  await expect(dialog.getByText(editedTitle).first()).toBeVisible();

  await dialog.getByRole('button', { name: `编辑 ${editedTitle}`, exact: true }).click();
  memberDialog = page.getByRole('dialog').filter({ has: page.getByLabel('标题') }).first();
  await expect(memberDialog).toBeVisible();
  await memberDialog.getByLabel('标题').fill(String(initialMetadata.title || archive.title));
  await memberDialog.getByRole('button', { name: '保存', exact: true }).click();
  await expect
    .poll(async () => (await fetchArchiveMetadata(page, baseURL, archive.id)).title)
    .toBe(archive.title);

  dialog = page.getByRole('dialog').filter({ has: page.getByLabel('名称') }).first();
  await expect(dialog).toBeVisible();
  await dialog.getByRole('button', { name: '取消', exact: true }).click();
  await expect(page.getByRole('dialog')).toHaveCount(0);
});

test('添加档案对话框会过滤已有成员并支持取消', async ({ page }) => {
  const { tankoubon, archives } = readState();
  await page.goto('/tankoubon?id=' + tankoubon.id);
  await expect(page.getByText(tankoubon.name).first()).toBeVisible();

  await page.getByRole('button', { name: '添加档案', exact: true }).first().click();
  const dialog = page.getByRole('dialog').filter({ hasText: '添加档案' }).first();
  await expect(dialog).toBeVisible();
  await dialog.getByPlaceholder('搜索档案...').fill(archives.moonlight.title);
  await dialog.getByRole('button', { name: '搜索', exact: true }).click();
  await expect(dialog.getByText('未找到匹配的档案').first()).toBeVisible();
  await dialog.getByRole('button', { name: '取消', exact: true }).click();
  await expect(dialog).toHaveCount(0);
});

test('合集批量移出选中成员后档案本身仍保留', async ({ page }) => {
  const { tankoubon, archives, baseURL } = readState();
  const archive = archives.hiddenGarden;

  if (!(await archiveIsInTankoubon(page, baseURL, archive.id, tankoubon.id))) {
    const add = await page.request.put(`${baseURL}/api/tankoubons/${tankoubon.id}/${archive.id}`);
    expect(add.ok()).toBeTruthy();
  }

  await page.goto('/tankoubon?id=' + tankoubon.id);
  await expect(page.getByText(tankoubon.name).first()).toBeVisible();
  await page.getByPlaceholder('在此合集中筛选...').fill('Hidden_Garden');
  await expect(page.getByText(archive.title, { exact: true }).first()).toBeVisible();

  await page.getByRole('button', { name: '选择', exact: true }).first().click({ force: true });
  await page.getByRole('button', { name: '移出合集', exact: true }).click();
  const confirm = page.getByRole('dialog').filter({ hasText: '从合集中移除已选档案' }).first();
  await expect(confirm).toBeVisible();
  await expect(confirm.getByText(/已选 1 个档案/)).toBeVisible();
  await confirm.getByRole('button', { name: '移除', exact: true }).click();

  await expect
    .poll(() => archiveIsInTankoubon(page, baseURL, archive.id, tankoubon.id))
    .toBe(false);
  await expect(page.getByText('已从合集中移除 1 个档案').first()).toBeVisible();

  const search = await page.request.get(
    `${baseURL}/api/search?page=1&pageSize=50&filter=${encodeURIComponent(archive.title)}`,
  );
  expect(search.ok()).toBeTruthy();
  const payload = await search.json();
  expect(
    (Array.isArray(payload?.data) ? payload.data : []).some(
      (item: any) => String(item?.arcid || item?.id || '') === archive.id,
    ),
  ).toBe(true);
});

test('合集批量操作明确区分移出合集与删除档案', async ({ page }) => {
  const { tankoubon } = readState();
  await page.goto('/tankoubon?id=' + tankoubon.id);
  await expect(page.getByText(tankoubon.name).first()).toBeVisible();

  await page.getByRole('button', { name: '选择', exact: true }).first().click({ force: true });
  const batchRemove = page.getByRole('button', { name: '移出合集', exact: true });
  const batchDelete = page.getByRole('button', { name: '删除档案', exact: true });
  await expect(batchRemove).toBeVisible();
  await expect(batchDelete).toBeVisible();

  await batchDelete.click();
  const confirm = page.getByRole('dialog').filter({ hasText: '删除档案' }).first();
  await expect(confirm).toBeVisible();
  await expect(confirm.getByText(/确定永久删除已选 1 个档案吗/)).toBeVisible();
  await expect(confirm.getByText(/档案记录及收藏、阅读进度等关联数据会被一并删除/)).toBeVisible();
  await confirm.getByRole('button', { name: '取消', exact: true }).click();
  await expect(confirm).toHaveCount(0);

  await page.getByRole('button', { name: '退出多选', exact: true }).click();
  await expect(batchRemove).toHaveCount(0);
});

test('合集可通过确认对话框删除', async ({ page }) => {
  const { baseURL } = readState();
  const title = 'E2E Delete Collection';
  const created = await page.request.put(baseURL + '/api/tankoubons?name=' + encodeURIComponent(title));
  expect(created.ok()).toBeTruthy();
  const createdPayload = await created.json();
  const id = String(createdPayload?.tankoubon_id || createdPayload?.data?.tankoubon_id || '');
  expect(id).not.toBe('');

  await page.goto('/tankoubon?id=' + id);
  await expect(page.getByText(title).first()).toBeVisible();
  await page.locator('button[title="删除"]').first().click();

  let confirm = page.getByRole('dialog').filter({ hasText: '删除合集' }).first();
  await expect(confirm).toBeVisible();
  await confirm.getByRole('button', { name: '取消', exact: true }).click();
  await expect(confirm).toHaveCount(0);
  await expect(page.getByText(title).first()).toBeVisible();

  await page.locator('button[title="删除"]').first().click();
  confirm = page.getByRole('dialog').filter({ hasText: '删除合集' }).first();
  await expect(confirm).toBeVisible();
  await confirm.getByRole('button', { name: '删除', exact: true }).click();

  await expect.poll(() => new URL(page.url()).pathname).toBe('/');
  await expect
    .poll(async () => {
      const response = await page.request.get(baseURL + '/api/tankoubons');
      if (!response.ok()) return true;
      const payload = await response.json();
      const result = payload?.result;
      const list = Array.isArray(result) ? result : result ? [result] : [];
      return list.some((item: any) => String(item?.tankoubon_id || '') === id);
    })
    .toBe(false);
});
