import { test, expect } from '../support/test';
import { readState } from '../support/state';

test('设置导航可跳转到全部管理子页面', async ({ page }) => {
  await page.goto('/settings');
  await expect(page.getByRole('heading', { name: '概览', exact: true }).first()).toBeVisible();

  const items = [
    { href: '/settings', heading: '概览' },
    { href: '/settings/auth', heading: '账户安全' },
    { href: '/settings/categories', heading: '分类管理' },
    { href: '/settings/tags', heading: '标签管理' },
    { href: '/settings/smart-filters', heading: '智能分类' },
    { href: '/settings/users', heading: '用户管理' },
    { href: '/settings/system', heading: '系统设置' },
    { href: '/settings/tasks', heading: '任务记录' },
    { href: '/settings/cron', heading: '定时任务管理' },
    { href: '/settings/plugins', heading: '插件管理' },
    { href: '/settings/stats', heading: '统计信息' },
  ];

  for (const item of items) {
    const link = page.locator('a[href="' + item.href + '"]:visible').first();
    await expect(link).toBeVisible();
    await link.click();
    await expect.poll(() => new URL(page.url()).pathname).toBe(item.href);
    await expect(page.getByRole('heading', { name: item.heading, exact: true }).first()).toBeVisible();
  }
});

test('插件页可打开安装对话框并检查更新，在线源页面可搜索', async ({ page }) => {
  await page.goto('/settings/plugins');
  await expect(page.getByRole('heading', { name: '插件管理', exact: true }).first()).toBeVisible();

  await page.getByRole('button', { name: '安装插件', exact: true }).first().click();
  const dialog = page.getByRole('dialog').filter({ hasText: '安装插件' }).first();
  await expect(dialog).toBeVisible();
  await expect(dialog.getByRole('tab', { name: '插件商店' })).toBeVisible();
  await dialog.getByRole('tab', { name: '自定义安装' }).click();
  await expect(dialog.locator('#plugin-url')).toBeVisible();
  await dialog.getByRole('button', { name: '取消', exact: true }).click();
  await expect(dialog).toHaveCount(0);

  await page.getByRole('button', { name: '检查更新', exact: true }).first().click();
  await expect(page.getByText('没有可检查更新的插件').first()).toBeVisible();

  await page.goto('/source');
  await expect(page.getByRole('heading', { name: '在线源', exact: true }).first()).toBeVisible();
  const sourceInput = page.getByPlaceholder('搜索在线归档...');
  await expect(sourceInput).toBeVisible();
  await sourceInput.fill('test');
  await expect(page.getByText('请选择在线源插件并搜索').first()).toBeVisible();
  await expect(page.getByRole('button', { name: '搜索', exact: true }).last()).toBeDisabled();
  await expect(page.getByRole('heading', { name: '在线源', exact: true }).first()).toBeVisible();
});

test('用户管理支持创建、重置密码校验、角色切换与删除', async ({ page }) => {
  const { baseURL } = readState();
  const username = 'e2e_temp_user';

  const fetchUsers = async () => {
    const response = await page.request.get(baseURL + '/api/auth/admin/users');
    expect(response.ok()).toBeTruthy();
    const payload = await response.json();
    return Array.isArray(payload?.data?.users) ? payload.data.users : [];
  };

  await page.goto('/settings/users');
  await expect(page.getByRole('heading', { name: '用户管理', exact: true }).first()).toBeVisible();
  await page.locator('#username').fill(username);
  await page.getByRole('button', { name: '创建用户', exact: true }).click();
  await expect(page.getByText(/用户创建成功/).first()).toBeVisible();

  const row = () =>
    page
      .getByText(username, { exact: true })
      .first()
      .locator('xpath=ancestor::div[.//button[normalize-space()="删除"]][1]');
  await expect(row()).toBeVisible();

  await row().getByRole('button', { name: '重置密码', exact: true }).click();
  const resetDialog = page.getByRole('dialog').filter({ hasText: '重置密码' }).first();
  await expect(resetDialog).toBeVisible();
  await resetDialog.locator('#newPassword').fill('secret123');
  await resetDialog.locator('#confirmNewPassword').fill('secret124');
  await resetDialog.getByRole('button', { name: '重置密码', exact: true }).click();
  await expect(page.getByText('两次输入的密码不一致').first()).toBeVisible();
  await resetDialog.getByRole('button', { name: '取消', exact: true }).click();
  await expect(resetDialog).toHaveCount(0);

  await row().getByRole('switch').first().click();
  await expect
    .poll(async () => {
      const users = await fetchUsers();
      const found = users.find((item: any) => item?.username === username);
      return Boolean(found?.isAdmin);
    })
    .toBe(true);

  await row().getByRole('button', { name: '删除', exact: true }).click();
  const confirm = page.getByRole('dialog').filter({ hasText: '确认删除用户' }).first();
  await expect(confirm).toBeVisible();
  await confirm.getByRole('button', { name: '删除', exact: true }).click();
  await expect(page.getByText(username, { exact: true })).toHaveCount(0);
  await expect
    .poll(async () => {
      const users = await fetchUsers();
      return users.some((item: any) => item?.username === username);
    })
    .toBe(false);
});

test('系统设置可切换分类并保存存储设置', async ({ page }) => {
  await page.goto('/settings/system');
  await expect(page.getByRole('heading', { name: '系统设置', exact: true }).first()).toBeVisible();
  await expect(page.getByRole('tab', { name: /存储设置/ })).toBeVisible();
  await expect(page.locator('#ASSET_PATH')).toBeVisible();

  const responsePromise = page.waitForResponse(
    (response) =>
      response.url().includes('/api/admin/system/settings/batch') &&
      response.request().method() === 'PUT',
  );
  await page.getByRole('button', { name: '保存', exact: true }).first().click();
  const response = await responsePromise;
  expect(response.status()).toBe(200);
  await expect(page.getByText('设置保存成功').first()).toBeVisible();

  await page.getByRole('tab', { name: /SSL 设置/ }).click();
  await expect(page.getByRole('tab', { name: /SSL 设置/ })).toHaveAttribute('aria-selected', 'true');
});

test('智能分类支持创建、排序、启停、编辑与删除', async ({ page }) => {
  await page.goto('/settings/smart-filters');
  await expect(page.getByRole('heading', { name: '智能分类', exact: true }).first()).toBeVisible();

  const nameA = 'E2E Filter Alpha';
  const nameB = 'E2E Filter Beta';
  const nameEdited = 'E2E Filter Gamma';
  const rowFor = (name: string) => page.locator('div[draggable="true"]').filter({ hasText: name }).first();
  const order = async () => {
    const texts = await page
      .locator('div[draggable="true"]')
      .evaluateAll((rows) => rows.map((row) => row.textContent || ''));
    return {
      alpha: texts.findIndex((text) => text.includes(nameA)),
      beta: texts.findIndex((text) => text.includes(nameB)),
    };
  };

  const createFilter = async (name: string, keyword: string) => {
    await page.getByRole('button', { name: '添加', exact: true }).click();
    const dialog = page.getByRole('dialog').last();
    await expect(dialog).toBeVisible();
    await dialog.getByLabel('名称 (中文)').fill(name);
    await dialog.getByLabel('关键词').fill(keyword);
    await dialog.getByRole('button', { name: '保存', exact: true }).click();
    await expect(dialog).toHaveCount(0);
    await expect(rowFor(name)).toBeVisible();
  };

  await createFilter(nameA, 'alpha');
  await createFilter(nameB, 'beta');
  await expect.poll(async () => {
    const current = await order();
    return current.alpha >= 0 && current.beta >= 0;
  }).toBe(true);

  const start = await order();
  const first = start.alpha < start.beta ? nameA : nameB;
  const second = start.alpha < start.beta ? nameB : nameA;

  await rowFor(second).getByRole('button', { name: '上移', exact: true }).click();
  await expect
    .poll(async () => {
      const current = await order();
      return current.alpha < current.beta;
    })
    .toBe(second === nameA);
  await rowFor(second).getByRole('button', { name: '下移', exact: true }).click();
  await expect
    .poll(async () => {
      const current = await order();
      return current.alpha < current.beta;
    })
    .toBe(first === nameA);

  const betaSwitch = rowFor(nameB).getByRole('switch').first();
  await expect(betaSwitch).toHaveAttribute('aria-checked', 'true');
  await betaSwitch.click();
  await expect(rowFor(nameB).getByRole('switch').first()).toHaveAttribute('aria-checked', 'false');
  await rowFor(nameB).getByRole('switch').first().click();
  await expect(rowFor(nameB).getByRole('switch').first()).toHaveAttribute('aria-checked', 'true');

  await rowFor(nameA).getByRole('button', { name: '编辑', exact: true }).click();
  const editDialog = page.getByRole('dialog').last();
  await expect(editDialog.getByLabel('名称 (中文)')).toBeVisible();
  await editDialog.getByLabel('名称 (中文)').fill(nameEdited);
  await editDialog.getByRole('button', { name: '保存', exact: true }).click();
  await expect(editDialog).toHaveCount(0);
  await expect(rowFor(nameEdited)).toBeVisible();

  await rowFor(nameB).getByRole('button', { name: '删除', exact: true }).click();
  let confirm = page.getByRole('dialog').filter({ hasText: '确认删除' }).last();
  await expect(confirm).toBeVisible();
  await confirm.getByRole('button', { name: '取消', exact: true }).click();
  await expect(confirm).toHaveCount(0);
  await expect(rowFor(nameB)).toBeVisible();

  for (const name of [nameEdited, nameB]) {
    await rowFor(name).getByRole('button', { name: '删除', exact: true }).click();
    confirm = page.getByRole('dialog').filter({ hasText: '确认删除' }).last();
    await expect(confirm).toBeVisible();
    await confirm.getByRole('button', { name: '删除', exact: true }).click();
    await expect(rowFor(name)).toHaveCount(0);
  }
});

test('标签管理支持导出、搜索、编辑与删除', async ({ page }) => {
  const { baseURL } = readState();
  const createResponse = await page.request.post(baseURL + '/api/admin/tags', {
    data: {
      namespace: 'e2e',
      name: 'tagprobe',
      translations: {
        zh: { text: 'E2E 标签', intro: '' },
        en: { text: 'E2E Tag', intro: '' },
      },
      links: 'https://example.com/e2e',
    },
  });
  expect(createResponse.ok()).toBeTruthy();

  await page.goto('/settings/tags');
  await expect(page.getByRole('heading', { name: '标签管理', exact: true }).first()).toBeVisible();

  const [download] = await Promise.all([
    page.waitForEvent('download', { timeout: 15_000 }),
    page.getByRole('button', { name: '导出', exact: true }).click(),
  ]);
  expect(download.suggestedFilename()).toMatch(/^tags-export-.*\.json$/);
  await expect(page.getByText('标签导出成功').first()).toBeVisible();

  const search = page.getByPlaceholder('搜索标签...');
  await search.fill('tagprobe');
  const rowFor = () =>
    page.locator('div.rounded-md.border').filter({ hasText: 'tagprobe' }).first();
  await expect(rowFor()).toBeVisible();

  await page.getByRole('button', { name: '清空', exact: true }).click();
  await expect(search).toHaveValue('');
  await search.fill('tagprobe');
  await expect(rowFor()).toBeVisible();

  await rowFor().getByRole('button', { name: '编辑', exact: true }).click();
  const dialog = page.getByRole('dialog').last();
  await expect(dialog.locator('#namespace')).toBeVisible();
  await dialog.getByRole('tab', { name: 'English' }).click();
  await dialog.locator('#enText').fill('E2E Tag Edited');
  await dialog.getByRole('button', { name: '保存更改', exact: true }).click();
  await expect(dialog).toHaveCount(0);
  await expect(page.getByText('标签更新成功').first()).toBeVisible();
  await expect(page.getByText('English: E2E Tag Edited').first()).toBeVisible();

  await rowFor().getByRole('button', { name: '删除', exact: true }).click();
  const confirm = page.getByRole('dialog').filter({ hasText: '确认删除标签' }).last();
  await expect(confirm).toBeVisible();
  await confirm.getByRole('button', { name: '删除', exact: true }).click();
  await expect(page.getByText('未找到标签').first()).toBeVisible();
  await expect(page.getByText('tagprobe', { exact: true })).toHaveCount(0);
});

test('定时任务支持创建、表达式校验、启停、编辑与删除', async ({ page }) => {
  await page.goto('/settings/cron');
  await expect(page.getByRole('heading', { name: '定时任务管理', exact: true }).first()).toBeVisible();
  await expect(page.getByRole('tab', { name: '定时任务列表' })).toBeVisible();
  await expect(page.getByRole('tab', { name: '启动任务设置' })).toBeVisible();

  await page.getByRole('button', { name: '创建定时任务', exact: true }).first().click();
  const dialog = page.getByRole('dialog').last();
  await expect(dialog).toBeVisible();
  await dialog.locator('#name').fill('E2E Cron Alpha');
  await dialog.getByRole('combobox').first().click();
  await page.getByRole('option', { name: /清理缓存/ }).first().click();
  await dialog.locator('#cronExpression').fill('*/5 * * * *');
  await dialog.getByRole('button', { name: '验证表达式', exact: true }).click();
  await expect(dialog.getByText('表达式有效').first()).toBeVisible();
  await dialog.getByRole('button', { name: '保存', exact: true }).click();
  await expect(dialog).toHaveCount(0);
  await expect(page.getByText('定时任务创建成功').first()).toBeVisible();

  const taskRow = (name: string) =>
    page
      .getByText(name, { exact: true })
      .first()
      .locator('xpath=ancestor::div[.//button[@title="删除"]][1]');

  let row = taskRow('E2E Cron Alpha');
  await expect(row).toBeVisible();

  await row.locator('button[title="禁用"]').click();
  await expect(taskRow('E2E Cron Alpha').locator('button[title="启用"]')).toBeVisible();
  await expect(page.getByText('定时任务已禁用').first()).toBeVisible();
  await taskRow('E2E Cron Alpha').locator('button[title="启用"]').click();
  await expect(taskRow('E2E Cron Alpha').locator('button[title="禁用"]')).toBeVisible();
  await expect(page.getByText('定时任务已启用').first()).toBeVisible();

  await taskRow('E2E Cron Alpha').locator('button[title="立即执行"]').click();
  await expect(page.getByText('任务已触发').first()).toBeVisible();
  row = taskRow('E2E Cron Alpha');
  await expect(row).toBeVisible();

  await row.locator('button[title="编辑"]').click();
  const editDialog = page.getByRole('dialog').last();
  await expect(editDialog.locator('#name')).toHaveValue('E2E Cron Alpha');
  await editDialog.locator('#name').fill('E2E Cron Beta');
  await editDialog.getByRole('button', { name: '保存', exact: true }).click();
  await expect(editDialog).toHaveCount(0);
  await expect(page.getByText('定时任务更新成功').first()).toBeVisible();
  await expect(page.getByText('E2E Cron Beta', { exact: true }).first()).toBeVisible();

  const editedRow = taskRow('E2E Cron Beta');
  await expect(editedRow).toBeVisible();
  await editedRow.locator('button[title="删除"]').click();
  const confirm = page.getByRole('dialog').filter({ hasText: '删除定时任务' }).last();
  await expect(confirm).toBeVisible();
  await confirm.getByRole('button', { name: '删除', exact: true }).click();
  await expect(page.getByText('定时任务删除成功').first()).toBeVisible();
  await expect(page.getByText('E2E Cron Beta', { exact: true })).toHaveCount(0);
});

test('任务记录支持状态标签页、翻页与刷新', async ({ page }) => {
  await page.goto('/settings/tasks');
  await expect(page.getByRole('heading', { name: '任务记录', exact: true }).first()).toBeVisible();
  const allTab = page.getByRole('tab', { name: /^全部/ });
  await expect(allTab).toBeVisible();

  const nextButton = page.getByRole('button', { name: '下一页', exact: true }).first();
  await expect(nextButton).toBeVisible();
  if (!(await nextButton.isDisabled())) {
    await nextButton.click();
    await expect(page.getByRole('button', { name: '上一页', exact: true }).first()).toBeEnabled();
    await expect
      .poll(async () => page.getByRole('button', { name: '2', exact: true }).first().getAttribute('class'))
      .toContain('bg-primary');
    await page.getByRole('button', { name: '上一页', exact: true }).first().click();
    await expect
      .poll(async () => page.getByRole('button', { name: '1', exact: true }).first().getAttribute('class'))
      .toContain('bg-primary');
  }

  for (const tabName of ['待执行', '执行中', '等待中', '已完成', '失败']) {
    const tab = page.getByRole('tab', { name: new RegExp('^' + tabName) });
    await tab.click();
    await expect(tab).toHaveAttribute('aria-selected', 'true');
  }

  await allTab.click();
  await page.getByRole('button', { name: '刷新', exact: true }).first().click();
  await expect(page.getByRole('tab', { name: /^全部/ })).toBeVisible();
});

test('账户安全可管理会话并创建与撤销 API Token', async ({ page }) => {
  const { baseURL } = readState();
  await page.goto('/settings/auth');
  await expect(page.getByRole('heading', { name: '账户安全', exact: true }).first()).toBeVisible();
  await expect(page.getByText('修改凭据').first()).toBeVisible();
  await expect(page.getByText('登录设备管理').first()).toBeVisible();
  await expect(page.getByText('API Token管理').first()).toBeVisible();
  await expect(page.getByText('当前设备').first()).toBeVisible();
  await expect(page.getByRole('button', { name: '退出其他设备', exact: true })).toBeVisible();
  await expect(page.getByRole('button', { name: '登出', exact: true }).first()).toBeVisible();

  const tokenName = 'e2e-token';
  await page.locator('#newTokenName').fill(tokenName);
  await page.getByRole('button', { name: '创建Token', exact: true }).click();
  const tokenInput = page.getByLabel('新Token已创建');
  await expect(tokenInput).toBeVisible();
  await expect.poll(async () => (await tokenInput.inputValue()).length).toBeGreaterThan(10);

  const tokenRow = () =>
    page
      .getByText(tokenName, { exact: true })
      .first()
      .locator('xpath=ancestor::div[.//button[normalize-space()="删除"]][1]');
  await expect(tokenRow()).toBeVisible();

  await tokenRow().getByRole('button', { name: '删除', exact: true }).click();
  const confirm = page.getByRole('dialog').filter({ hasText: '确认撤销 Token' }).last();
  await expect(confirm).toBeVisible();
  await confirm.getByRole('button', { name: '撤销 Token', exact: true }).click();
  await expect(page.getByText(tokenName, { exact: true })).toHaveCount(0);
  await expect
    .poll(async () => {
      const response = await page.request.get(baseURL + '/api/auth/tokens');
      if (!response.ok()) return true;
      const payload = await response.json();
      const tokens = Array.isArray(payload?.data?.tokens) ? payload.data.tokens : [];
      return tokens.some((token: any) => token?.name === tokenName);
    })
    .toBe(false);
});
