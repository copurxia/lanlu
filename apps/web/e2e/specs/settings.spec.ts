import { test, expect } from '../support/test';
import { readState } from '../support/state';

test('设置页可访问且分类管理展示种子分类', async ({ page }) => {
  const { category } = readState();
  await page.goto('/settings');
  await expect(page.getByRole('heading').first()).toBeVisible();
  await page.goto('/settings/categories');
  await expect(page.getByText(category.name).first()).toBeVisible();
});

test('主题切换会更新根元素类', async ({ page }) => {
  await page.goto('/');
  const html = page.locator('html');
  const before = await html.getAttribute('class');
  const toggle = page.getByRole('button', { name: /切换到(深色|浅色|跟随系统)/ }).first();
  await expect(toggle).toBeVisible();
  await toggle.click();
  await expect.poll(async () => await html.getAttribute('class')).not.toBe(before);
  const afterToggle = await html.getAttribute('class');
  await page.reload();
  await expect.poll(async () => await html.getAttribute('class')).toBe(afterToggle);
});

test('分类支持创建、编辑与删除确认流程', async ({ page }) => {
  await page.goto('/settings/categories');
  await page.getByRole('button', { name: '创建分类' }).click();
  await page.locator('#create-name').fill('E2E Temp Category');
  await page.locator('#create-scan-path').fill('/tmp');
  await page.getByRole('dialog').getByRole('button', { name: '创建分类' }).click();
  await expect(page.getByText('E2E Temp Category', { exact: true }).first()).toBeVisible();

  const card = page
    .getByText('E2E Temp Category', { exact: true })
    .first()
    .locator('xpath=ancestor::div[.//button[@aria-label="删除"]][1]');
  await card.getByRole('button', { name: '编辑' }).click();
  const dialog = page.getByRole('dialog');
  await expect(dialog.locator('#edit-name')).toBeVisible();
  await dialog.locator('#edit-description').fill('updated by e2e');
  await dialog.getByRole('button', { name: '保存修改' }).click();
  await expect(page.getByText('updated by e2e').first()).toBeVisible();

  const updatedCard = page
    .getByText('E2E Temp Category', { exact: true })
    .first()
    .locator('xpath=ancestor::div[.//button[@aria-label="删除"]][1]');
  await updatedCard.getByRole('button', { name: '删除' }).click();
  let confirm = page.getByRole('dialog').last();
  await expect(confirm).toBeVisible();
  await confirm.getByRole('button', { name: '取消', exact: true }).click();
  await expect(confirm).toHaveCount(0);
  await expect(page.getByText('E2E Temp Category', { exact: true }).first()).toBeVisible();

  await updatedCard.getByRole('button', { name: '删除' }).click();
  confirm = page.getByRole('dialog').last();
  await expect(confirm).toBeVisible();
  await confirm.getByRole('button', { name: '删除', exact: true }).click();
  await expect(page.getByText('E2E Temp Category', { exact: true })).toHaveCount(0);
});
