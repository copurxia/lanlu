import { test, expect } from '../support/test';
import { readState } from '../support/state';
import { makePng, makeZip } from '../support/fixtures';

async function fetchArchiveMetadata(page: import('@playwright/test').Page, baseURL: string, id: string) {
  const response = await page.request.get(baseURL + '/api/archives/' + id + '/metadata');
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

async function findTankoubonIdByTitle(page: import('@playwright/test').Page, baseURL: string, title: string) {
  const response = await page.request.get(baseURL + '/api/tankoubons');
  if (!response.ok()) return '';
  const payload = await response.json();
  const result = payload?.result;
  const list = Array.isArray(result) ? result : result ? [result] : [];
  const hit = list.find((item: any) => String(item?.title || '') === title);
  return hit ? String(hit.tankoubon_id || '') : '';
}

test('归档详情可切换收藏与已读/新状态并持久化', async ({ page }) => {
  const { archives, baseURL } = readState();
  const archive = archives.moonlight;
  const initial = await fetchArchiveMetadata(page, baseURL, archive.id);
  const initialFavorite = Boolean(initial.isfavorite);
  const initialIsNew = Boolean(initial.isnew);

  await page.goto('/archive?id=' + archive.id);
  await expect(page.getByText(archive.title).first()).toBeVisible();

  await page
    .getByRole('button', { name: initialFavorite ? '取消收藏' : '收藏', exact: true })
    .first()
    .click();
  await expect
    .poll(async () => Boolean((await fetchArchiveMetadata(page, baseURL, archive.id)).isfavorite))
    .toBe(!initialFavorite);
  await page
    .getByRole('button', { name: initialFavorite ? '收藏' : '取消收藏', exact: true })
    .first()
    .click();
  await expect
    .poll(async () => Boolean((await fetchArchiveMetadata(page, baseURL, archive.id)).isfavorite))
    .toBe(initialFavorite);

  const firstAction = initialIsNew ? '标记为已读' : '标记为新';
  const secondAction = initialIsNew ? '标记为新' : '标记为已读';
  await page.getByRole('button', { name: firstAction, exact: true }).first().click();
  await expect
    .poll(async () => Boolean((await fetchArchiveMetadata(page, baseURL, archive.id)).isnew))
    .toBe(!initialIsNew);
  await expect(page.getByRole('button', { name: secondAction, exact: true }).first()).toBeVisible();
  await page.getByRole('button', { name: secondAction, exact: true }).first().click();
  await expect
    .poll(async () => Boolean((await fetchArchiveMetadata(page, baseURL, archive.id)).isnew))
    .toBe(initialIsNew);
});

test('归档预览可在缩略图、列表、文件树之间切换并进入阅读器', async ({ page }) => {
  const { archives } = readState();
  const archive = archives.moonlight;
  await page.goto('/archive?id=' + archive.id);
  await expect(page.getByText(archive.title).first()).toBeVisible();

  const thumbnailsButton = page.getByRole('button', { name: '切换为缩略图视图' });
  const listButton = page.getByRole('button', { name: '切换为列表视图' });
  const treeButton = page.getByRole('button', { name: '切换为文件树视图' });

  await expect(thumbnailsButton).toBeVisible();
  await expect(thumbnailsButton).toHaveAttribute('aria-pressed', 'true');
  await expect(page.locator('a[href*="/reader?id="]').first()).toBeVisible();

  await listButton.click();
  await expect(listButton).toHaveAttribute('aria-pressed', 'true');
  await expect(thumbnailsButton).toHaveAttribute('aria-pressed', 'false');
  await expect(page.locator('a[href*="/reader?id="]').first()).toBeVisible();

  await treeButton.click();
  await expect(treeButton).toHaveAttribute('aria-pressed', 'true');
  await expect(page.getByRole('link', { name: /001\.png/ }).first()).toBeVisible();

  await thumbnailsButton.click();
  await expect(thumbnailsButton).toHaveAttribute('aria-pressed', 'true');
  await page.locator('a[href*="/reader?id="]').first().click();

  await expect(page).toHaveURL(new RegExp('/reader\\?id=' + archive.id + '&page=1'));
  await expect(page.getByAltText('页面 1').first()).toBeVisible();
});

test('归档可加入、移出已有合集并通过对话框创建新合集', async ({ page }) => {
  const { archives, tankoubon, baseURL } = readState();
  const archive = archives.hiddenGarden;
  const createdTitle = 'E2E Temp Collection';

  // Ensure the archive starts outside the seeded collection.
  if (await archiveIsInTankoubon(page, baseURL, archive.id, tankoubon.id)) {
    const cleanup = await page.request.delete(
      baseURL + '/api/tankoubons/' + tankoubon.id + '/' + archive.id,
    );
    expect(cleanup.ok()).toBeTruthy();
  }

  await page.goto('/archive?id=' + archive.id);
  await expect(page.getByText(archive.title).first()).toBeVisible();

  await page.getByRole('button', { name: '添加到合集', exact: true }).first().click();
  let dialog = page.getByRole('dialog').filter({ hasText: '已有合集' }).first();
  await expect(dialog).toBeVisible();
  await expect(dialog.getByText(tankoubon.name, { exact: true }).first()).toBeVisible();

  // Search filter inside the dialog
  const searchInput = dialog.getByPlaceholder('搜索合集...');
  await searchInput.fill('no-such-collection-zzz');
  await expect(dialog.getByText('未找到匹配的合集').first()).toBeVisible();
  await searchInput.fill(tankoubon.name);

  const row = dialog
    .locator('div.flex.items-center.justify-between')
    .filter({ hasText: tankoubon.name })
    .first();
  await expect(row).toBeVisible();
  await row.getByRole('button', { name: '添加', exact: true }).click();

  await expect(dialog).toHaveCount(0);
  await expect(page.getByText('成功添加到合集').first()).toBeVisible();
  await expect
    .poll(() => archiveIsInTankoubon(page, baseURL, archive.id, tankoubon.id))
    .toBe(true);

  // Reopen: archive is now a member, so removal is offered.
  await page.getByRole('button', { name: '添加到合集', exact: true }).first().click();
  dialog = page.getByRole('dialog').filter({ hasText: '已有合集' }).first();
  await expect(dialog).toBeVisible();
  const memberRow = dialog
    .locator('div.flex.items-center.justify-between')
    .filter({ hasText: tankoubon.name })
    .first();
  await memberRow.getByRole('button', { name: '移除', exact: true }).click();

  const removeConfirm = page.getByRole('dialog').filter({ hasText: '确认移除' }).first();
  await expect(removeConfirm).toBeVisible();
  await removeConfirm.getByRole('button', { name: '移除', exact: true }).click();
  await expect(page.getByText('成功从合集中移除').first()).toBeVisible();
  await expect
    .poll(() => archiveIsInTankoubon(page, baseURL, archive.id, tankoubon.id))
    .toBe(false);
  await expect(
    dialog
      .locator('div.flex.items-center.justify-between')
      .filter({ hasText: tankoubon.name })
      .first()
      .getByRole('button', { name: '添加', exact: true }),
  ).toBeVisible();

  // Create a new collection and add the current archive.
  await dialog.getByRole('button', { name: '创建新合集', exact: true }).click();
  const nameInput = dialog.getByPlaceholder('输入合集名称');
  await expect(nameInput).toBeVisible();
  await nameInput.fill(createdTitle);
  await dialog.getByRole('button', { name: '创建', exact: true }).click();

  await expect(dialog).toHaveCount(0);
  await expect(page.getByText('成功创建合集并添加').first()).toBeVisible();
  await expect
    .poll(() => findTankoubonIdByTitle(page, baseURL, createdTitle), { timeout: 15_000 })
    .not.toBe('');
  const createdId = await findTankoubonIdByTitle(page, baseURL, createdTitle);
  await expect
    .poll(() => archiveIsInTankoubon(page, baseURL, archive.id, createdId))
    .toBe(true);

  const cleanup = await page.request.delete(baseURL + '/api/tankoubons/' + createdId);
  expect(cleanup.ok()).toBeTruthy();
});

test('归档详情可通过确认流程删除临时上传档案', async ({ page }) => {
  const { category, baseURL } = readState();
  const fileName = 'Delete_Me_Comic.cbz';
  const zip = makeZip([
    { name: '001.png', data: makePng(240, 360, [150, 90, 60], 0) },
    { name: '002.png', data: makePng(240, 360, [150, 90, 60], 1) },
  ]);

  await page.goto('/');
  await page.getByRole('button', { name: readState().admin.username, exact: true }).first().click();
  await page.getByRole('menuitem', { name: '上传档案' }).click();
  const drawer = page.getByRole('dialog').filter({ hasText: '上传档案' }).first();
  await expect(drawer).toBeVisible();
  await expect(drawer.getByText(category.name).first()).toBeVisible();
  await drawer.locator('input[type="file"]').setInputFiles({
    name: fileName,
    mimeType: 'application/zip',
    buffer: zip,
  });
  await expect(drawer.getByText('成功').first()).toBeVisible({ timeout: 20_000 });

  let archiveId = '';
  for (let attempt = 0; attempt < 40 && !archiveId; attempt += 1) {
    const response = await page.request.get(
      baseURL + '/api/search?page=1&pageSize=50&filter=Delete_Me_Comic',
    );
    if (response.ok()) {
      const payload = await response.json();
      const items = Array.isArray(payload?.data) ? payload.data : [];
      const hit = items.find((item: any) => String(item?.filename || '') === fileName);
      if (hit) archiveId = String(hit.arcid || hit.id || '');
    }
    if (!archiveId) await page.waitForTimeout(500);
  }
  expect(archiveId).not.toBe('');

  await page.goto('/archive?id=' + archiveId);
  const deleteButton = page.getByRole('button', { name: '删除', exact: true }).first();
  await expect(deleteButton).toBeVisible();
  await deleteButton.click();

  let confirmDialog = page.getByRole('dialog').filter({ hasText: '确认删除' }).first();
  await expect(confirmDialog).toBeVisible();
  await expect(confirmDialog.getByText('确认删除', { exact: true }).first()).toBeVisible();

  // 取消删除不应移除档案。
  await confirmDialog.getByRole('button', { name: '取消', exact: true }).click();
  await expect(confirmDialog).toHaveCount(0);
  const stillThere = await page.request.get(
    baseURL + '/api/search?page=1&pageSize=50&filter=Delete_Me_Comic',
  );
  expect(stillThere.ok()).toBeTruthy();
  const stillPayload = await stillThere.json();
  expect(
    (Array.isArray(stillPayload?.data) ? stillPayload.data : []).some(
      (item: any) => String(item?.arcid || item?.id || '') === archiveId,
    ),
  ).toBe(true);

  await page.getByRole('button', { name: '删除', exact: true }).first().click();
  confirmDialog = page.getByRole('dialog').filter({ hasText: '确认删除' }).first();
  await expect(confirmDialog).toBeVisible();
  await confirmDialog.getByRole('button', { name: '删除', exact: true }).click();

  await expect.poll(() => new URL(page.url()).pathname).toBe('/');
  await expect
    .poll(async () => {
      const response = await page.request.get(
        baseURL + '/api/search?page=1&pageSize=50&filter=Delete_Me_Comic',
      );
      if (!response.ok()) return false;
      const payload = await response.json();
      const items = Array.isArray(payload?.data) ? payload.data : [];
      return items.some((item: any) => String(item?.filename || '') === fileName);
    })
    .toBe(false);
});
