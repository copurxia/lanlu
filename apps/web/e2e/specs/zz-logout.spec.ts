import { test, expect } from '../support/test';
import { readState } from '../support/state';

test('退出登录后回到登录页且受保护页面重定向', async ({ page }) => {
  const { admin, archives } = readState();
  await page.goto('/');
  await expect(page.getByAltText(archives.hiddenGarden.title).first()).toBeVisible();

  await page.getByRole('button', { name: admin.username, exact: true }).first().click();
  await page.getByRole('menuitem', { name: '退出登录' }).click();

  await expect(page).toHaveURL(/\/login/);
  await expect(page.getByPlaceholder('请输入用户名')).toBeVisible();

  await page.goto('/library');
  await expect(page).toHaveURL(/\/login/);
});
