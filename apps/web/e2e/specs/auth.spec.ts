import { test, expect } from '../support/test';
import { adminAuth } from '../support/auth';
import { readState } from '../support/state';

test.use({ storageState: { cookies: [], origins: [] } });

test('未登录访问受保护页面时跳转到登录页', async ({ page }) => {
  await page.goto('/library');
  await expect(page).toHaveURL(/\/login/);
  await expect(page.getByPlaceholder('请输入用户名')).toBeVisible();
});

test('错误凭据登录失败并停留在登录页', async ({ page }) => {
  const { username } = adminAuth(readState());
  await page.goto('/login');
  await page.getByPlaceholder('请输入用户名').fill(username);
  await page.locator('input[type="password"]').fill('wrong-value');
  await page.getByRole('button', { name: '登录', exact: true }).click();
  await expect(page).toHaveURL(/\/login/);
  await expect(page.locator('.text-destructive').first()).toBeVisible();
});

test('管理员凭据可以成功登录并进入首页', async ({ page }) => {
  const { username, secret } = adminAuth(readState());
  await page.goto('/login');
  await page.getByPlaceholder('请输入用户名').fill(username);
  await page.locator('input[type="password"]').fill(secret);
  await page.getByRole('button', { name: '登录', exact: true }).click();
  await expect(page).not.toHaveURL(/\/login/);
  await expect(page.getByRole('button', { name: username, exact: true }).first()).toBeVisible();
});
