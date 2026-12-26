import { test, expect } from '../support/test';
import { readState } from '../support/state';
import { makePng, makeZip } from '../support/fixtures';

async function openUploadDrawer(page: import('@playwright/test').Page) {
  const state = readState();
  await page.goto('/');
  await page.getByRole('button', { name: state.admin.username, exact: true }).first().click();
  await page.getByRole('menuitem', { name: '上传档案' }).click();
  const drawer = page.getByRole('dialog').filter({ hasText: '上传档案' }).first();
  await expect(drawer).toBeVisible();
  await expect(drawer.getByText(state.category.name).first()).toBeVisible();
  return drawer;
}

test('上传抽屉对不支持的文件给出明确提示', async ({ page }) => {
  const drawer = await openUploadDrawer(page);
  const fileInput = drawer.locator('input[type="file"]');
  await fileInput.setInputFiles({
    name: 'not-an-archive.txt',
    mimeType: 'text/plain',
    buffer: Buffer.from('plain text is not an archive'),
  });

  await expect(page.getByText('不支持的文件格式: .txt').first()).toBeVisible();
  await expect(drawer.getByText('not-an-archive.txt')).toHaveCount(0);
  await expect(drawer.getByText('文件列表')).toHaveCount(0);
});

test('上传 CBZ 后显示成功状态并可检索到档案', async ({ page }) => {
  const { baseURL } = readState();
  const drawer = await openUploadDrawer(page);
  const fileName = 'Upload_Regression_Comic.cbz';
  const zip = makeZip([
    { name: '001.png', data: makePng(300, 450, [40, 130, 210], 0) },
    { name: '002.png', data: makePng(300, 450, [40, 130, 210], 1) },
  ]);

  await drawer.locator('input[type="file"]').setInputFiles({
    name: fileName,
    mimeType: 'application/zip',
    buffer: zip,
  });

  await expect(drawer.getByText(fileName).first()).toBeVisible();
  await expect(drawer.getByText('成功').first()).toBeVisible({ timeout: 20_000 });

  await expect
    .poll(
      async () => {
        const response = await page.request.get(
          `${baseURL}/api/search?page=1&pageSize=50&filter=Upload_Regression_Comic`,
        );
        const payload = await response.json();
        const items = Array.isArray(payload.data) ? payload.data : [];
        return items.some((item: Record<string, unknown>) => String(item.filename || '') === fileName);
      },
      { timeout: 30_000, intervals: [500, 1000, 2000] },
    )
    .toBe(true);
});

test('重复上传同一文件时提示已存在并可强制覆盖', async ({ page }) => {
  const drawer = await openUploadDrawer(page);
  const fileName = 'Upload_Overwrite_Probe.cbz';
  const zip = makeZip([{ name: '001.png', data: makePng(240, 360, [120, 80, 190], 0) }]);
  const fileInput = drawer.locator('input[type="file"]');

  await fileInput.setInputFiles({ name: fileName, mimeType: 'application/zip', buffer: zip });
  await expect(drawer.getByText('成功').first()).toBeVisible({ timeout: 20_000 });

  await fileInput.setInputFiles({ name: fileName, mimeType: 'application/zip', buffer: zip });
  const overwriteButton = drawer.getByRole('button', { name: '强制覆盖' }).first();
  await expect(overwriteButton).toBeVisible({ timeout: 20_000 });
  await expect(drawer.getByText(`文件已存在: ${fileName}`).first()).toBeVisible();

  await overwriteButton.click();
  await expect(drawer.getByRole('button', { name: '强制覆盖' })).toHaveCount(0, { timeout: 20_000 });
  await expect.poll(async () => drawer.getByText('成功').count(), { timeout: 20_000 }).toBe(2);
});

test('上传抽屉可切换到在线下载标签页并校验链接输入', async ({ page }) => {
  const drawer = await openUploadDrawer(page);
  await drawer.getByRole('tab', { name: '在线下载' }).click();
  await expect(drawer.locator('#url-input')).toBeVisible();
  await expect(drawer.getByText('下载链接（每行一个）')).toBeVisible();

  const addButton = drawer.getByRole('button', { name: '添加下载任务' });
  await expect(addButton).toBeDisabled();
  await drawer.locator('#url-input').fill('   \n\t  ');
  await expect(addButton).toBeDisabled();
  await drawer.locator('#url-input').fill('https://example.invalid/demo.cbz');
  await expect(addButton).toBeEnabled();

  await drawer.getByRole('tab', { name: '上传档案' }).click();
  await expect(drawer.locator('input[type="file"]')).toHaveCount(1);
});
