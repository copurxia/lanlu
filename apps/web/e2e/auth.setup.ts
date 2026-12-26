import { test as setup, expect } from './support/test';
import { adminAuth } from './support/auth';
import { readState } from './support/state';
import { STORAGE_STATE_FILE } from './support/paths';

setup('通过登录页登录并保存会话', async ({ page }) => {
  const { username, secret } = adminAuth(readState());
  await page.goto('/login');
  await expect(page.getByPlaceholder('请输入用户名')).toBeVisible();
  await page.getByPlaceholder('请输入用户名').fill(username);
  await page.locator('input[type="password"]').fill(secret);
  await page.getByRole('button', { name: '登录', exact: true }).click();
  await expect(page).not.toHaveURL(/\/login/);
  await expect(page.getByPlaceholder('请输入用户名')).toHaveCount(0);
  await page.context().storageState({ path: STORAGE_STATE_FILE });
});
