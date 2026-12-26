import { test, expect } from '../support/test';
import { readState } from '../support/state';

test('归档详情展示元数据、阅读入口与所属合集', async ({ page }) => {
  const { archives, tankoubon } = readState();
  const archive = archives.moonlight;
  await page.goto(`/archive?id=${archive.id}`);
  await expect(page.getByText(archive.title).first()).toBeVisible();
  await expect(page.getByText(`页数 ${archive.pageCount}`).first()).toBeVisible();
  const readLink = page.getByRole('link', { name: /开始阅读/ }).first();
  await expect(readLink).toBeVisible();
  await expect(readLink).toHaveAttribute('href', new RegExp(`/reader\\?id=${archive.id}`));
  await expect(page.getByText('所属合集').first()).toBeVisible();
  await expect(page.getByText(tankoubon.name).first()).toBeVisible();
});

test('归档编辑可通过标签字段添加多个标签并保存', async ({ page }) => {
  const { archives, baseURL } = readState();
  const archive = archives.hiddenGarden;
  await page.goto(`/archive?id=${archive.id}`);
  await page.locator('button[title="编辑"]').first().click();

  const dialog = page.getByRole('dialog').first();
  await expect(dialog).toBeVisible();
  await expect(dialog.getByLabel('标题')).toBeVisible();

  const tagInput = dialog.getByLabel('标签');
  await tagInput.fill('artist:tagprobe');
  await tagInput.press('Enter');
  await expect(dialog.getByText('artist:tagprobe')).toBeVisible();
  // Enter in the tag input must not close or submit the dialog.
  await expect(dialog).toBeVisible();

  await tagInput.fill('series:tagprobe2');
  await tagInput.press('Enter');
  await expect(dialog.getByText('series:tagprobe2')).toBeVisible();

  await dialog.getByRole('button', { name: '保存' }).click();
  await expect(dialog).toHaveCount(0);

  await expect
    .poll(
      async () => {
        const response = await page.request.get(`${baseURL}/api/archives/${archive.id}/metadata`);
        const payload = await response.json();
        const tags = Array.isArray(payload.tags)
          ? payload.tags.map(String)
          : String(payload.tags || '').split(',').map((tag) => tag.trim()).filter(Boolean);
        return {
          first: tags.includes('artist:tagprobe'),
          second: tags.includes('series:tagprobe2'),
        };
      },
      { timeout: 10_000 },
    )
    .toEqual({ first: true, second: true });
});
