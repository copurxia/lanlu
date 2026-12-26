import { test, expect } from '../support/test';
import { readState } from '../support/state';

test('全部已注册前端路由可加载且无控制台错误', async ({ page }) => {
  const { archives, tankoubon } = readState();
  const errors: string[] = [];
  let current = '';
  page.on('console', (msg) => {
    if (msg.type() === 'error') errors.push(current + ': ' + msg.text());
  });
  page.on('pageerror', (err) => errors.push(current + ': ' + err.message));

  const routes: Array<{ path: string; waitForUrl?: RegExp; check: () => Promise<void> }> = [
    {
      path: '/',
      check: async () => {
        await expect(page.getByRole('heading', { name: '分类', exact: true }).first()).toBeVisible();
      },
    },
    {
      path: '/archive?id=' + archives.moonlight.id,
      check: async () => {
        await expect(page.getByText(archives.moonlight.title).first()).toBeVisible();
      },
    },
    {
      path: '/reader?id=' + archives.moonlight.id + '&page=1',
      check: async () => {
        await expect(page.getByAltText('页面 1').first()).toBeVisible();
      },
    },
    {
      path: '/tankoubon?id=' + tankoubon.id,
      check: async () => {
        await expect(page.getByText(tankoubon.name).first()).toBeVisible();
      },
    },
    {
      path: '/library',
      check: async () => {
        await expect(page).toHaveURL(/\/library/);
        await expect(page.getByRole('heading', { name: '我的书架' }).first()).toBeVisible();
      },
    },
    {
      path: '/source',
      check: async () => {
        await expect(page.getByRole('heading', { name: '在线源', exact: true }).first()).toBeVisible();
      },
    },
    {
      path: '/settings',
      check: async () => {
        await expect(page.getByRole('heading', { name: '概览', exact: true }).first()).toBeVisible();
      },
    },
    {
      path: '/settings/users',
      check: async () => {
        await expect(page.getByRole('heading', { name: '用户管理', exact: true }).first()).toBeVisible();
      },
    },
    {
      path: '/settings/tasks',
      check: async () => {
        await expect(page.getByRole('heading', { name: '任务记录', exact: true }).first()).toBeVisible();
      },
    },
    {
      path: '/settings/tags',
      check: async () => {
        await expect(page.getByRole('heading', { name: '标签管理', exact: true }).first()).toBeVisible();
      },
    },
    {
      path: '/settings/system',
      check: async () => {
        await expect(page.getByRole('heading', { name: '系统设置', exact: true }).first()).toBeVisible();
      },
    },
    {
      path: '/settings/cron',
      check: async () => {
        await expect(page.getByRole('heading', { name: '定时任务管理', exact: true }).first()).toBeVisible();
      },
    },
    {
      path: '/settings/stats',
      check: async () => {
        await expect(page.getByText('统计信息').first()).toBeVisible();
      },
    },
    {
      path: '/settings/server-info',
      waitForUrl: /\/settings\/stats$/,
      check: async () => {
        await expect(page.getByText('统计信息').first()).toBeVisible();
      },
    },
    {
      path: '/settings/categories',
      check: async () => {
        await expect(page.getByRole('heading', { name: '分类管理', exact: true }).first()).toBeVisible();
      },
    },
    {
      path: '/settings/smart-filters',
      check: async () => {
        await expect(page.getByRole('heading', { name: '智能分类', exact: true }).first()).toBeVisible();
      },
    },
    {
      path: '/settings/auth',
      check: async () => {
        await expect(page.getByRole('heading', { name: '账户安全', exact: true }).first()).toBeVisible();
      },
    },
    {
      path: '/settings/plugins',
      check: async () => {
        await expect(page.getByRole('heading', { name: '插件管理', exact: true }).first()).toBeVisible();
      },
    },
    {
      path: '/login',
      waitForUrl: /\/$/,
      check: async () => {
        await expect(page.getByRole('heading', { name: '分类', exact: true }).first()).toBeVisible();
      },
    },
  ];

  for (const route of routes) {
    current = route.path;
    await page.goto(route.path);
    if (route.waitForUrl) {
      await expect(page).toHaveURL(route.waitForUrl);
    }
    await route.check();
    await page.waitForTimeout(150);
  }

  expect(errors, 'console/page errors detected:\n' + errors.join('\n')).toEqual([]);
});

test('未匹配路由展示 404 页面', async ({ page }) => {
  await page.goto('/does-not-exist');
  await expect(page.getByRole('heading', { name: '404' }).first()).toBeVisible();
});
