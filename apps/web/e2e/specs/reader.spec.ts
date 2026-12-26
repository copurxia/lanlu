import { test, expect } from '../support/test';
import { readState } from '../support/state';

test('阅读器加载页面并支持键盘翻页', async ({ page }) => {
  const archive = readState().archives.moonlight;
  await page.goto(`/reader?id=${archive.id}`);
  const pageOne = page.getByAltText('页面 1').first();
  await expect(pageOne).toBeVisible();
  await expect
    .poll(async () => pageOne.evaluate((img: HTMLImageElement) => img.complete && img.naturalWidth > 0))
    .toBe(true);
  await expect(page.getByText(/1\/\d+/).first()).toBeVisible();
  await expect(page.getByText(/第 1 页，共 \d+ 页/).first()).toBeVisible();

  await page.keyboard.press('ArrowRight');
  await expect(page.getByText(/2\/\d+/).first()).toBeVisible();
  await expect(page.getByText(/第 2 页，共 \d+ 页/).first()).toBeVisible();
  const pageTwo = page.getByAltText('页面 2').first();
  await expect(pageTwo).toBeVisible();
  await expect
    .poll(async () => pageTwo.evaluate((img: HTMLImageElement) => img.complete && img.naturalWidth > 0))
    .toBe(true);
});

test('阅读器 Home/End 跳转到首末页且同一页进度不会重复写入', async ({ page }) => {
  const archive = readState().archives.hiddenGarden;
  const progressRequests: string[] = [];
  page.on('request', (request) => {
    if (request.method() === 'PUT' && request.url().includes('/progress/')) {
      progressRequests.push(request.url());
    }
  });

  await page.goto(`/reader?id=${archive.id}&page=3`);
  await expect(page.getByAltText('页面 3').first()).toBeVisible();
  await expect(page.getByText(`3/${archive.pageCount}`).first()).toBeVisible();
  await expect(page.getByText(`第 3 页，共 ${archive.pageCount} 页`).first()).toBeVisible();

  // Initial open should write progress once (debounced), never 3 times.
  await page.waitForTimeout(800);
  expect(progressRequests.filter((url) => url.endsWith(`/${archive.id}/progress/3`))).toHaveLength(1);
  expect(progressRequests).toHaveLength(1);

  // End jumps to the last real page, Home jumps back to the first page.
  progressRequests.length = 0;
  await page.keyboard.press('End');
  await expect(page.getByText(`第 ${archive.pageCount} 页，共 ${archive.pageCount} 页`).first()).toBeVisible();
  await page.keyboard.press('Home');
  await expect(page.getByText(`第 1 页，共 ${archive.pageCount} 页`).first()).toBeVisible();
  await page.waitForTimeout(800);
  expect(progressRequests).toHaveLength(1);
  expect(progressRequests[0]).toMatch(new RegExp(`/${archive.id}/progress/1$`));

  // Rapid flips are debounced into a single write for the final page.
  progressRequests.length = 0;
  for (let i = 0; i < 3; i += 1) await page.keyboard.press('ArrowRight');
  await expect(page.getByText(`4/${archive.pageCount}`).first()).toBeVisible();
  await page.waitForTimeout(800);
  expect(progressRequests).toHaveLength(1);
  expect(progressRequests[0]).toMatch(new RegExp(`/${archive.id}/progress/4$`));
});

test('阅读器设置面板按需请求标签翻译且只打开一个面板', async ({ page }) => {
  const archive = readState().archives.moonlight;
  const translationRequests: string[] = [];
  page.on('request', (request) => {
    if (request.url().includes('/api/tags/translations')) translationRequests.push(request.url());
  });

  await page.goto(`/reader?id=${archive.id}&page=1`);
  await expect(page.getByAltText('页面 1').first()).toBeVisible();
  await page.waitForTimeout(400);
  expect(translationRequests).toHaveLength(0);

  await page.getByRole('button', { name: '设置', exact: true }).first().click();
  await expect(page.getByRole('dialog').first()).toBeVisible();
  await expect.poll(() => translationRequests.length).toBe(1);
  await page.waitForTimeout(500);
  expect(translationRequests).toHaveLength(1);
  expect(await page.getByRole('dialog').count()).toBe(1);
});

test('合集末页自动跳转下一话后页码与进度保持一致', async ({ page }) => {
  const { archives, tankoubon, baseURL } = readState();
  const archived = archives.moonlight;
  const next = archives.starAtlas;
  const progressRequests: string[] = [];
  page.on('request', (request) => {
    if (request.method() === 'PUT' && request.url().includes('/progress/')) {
      progressRequests.push(request.url().replace(baseURL, ''));
    }
  });

  await page.goto(`/reader?id=${archived.id}&tankoubon=${tankoubon.id}&page=${archived.pageCount}`);
  await expect(page.getByAltText(`页面 ${archived.pageCount}`).first()).toBeVisible();
  await expect(page.getByText(`${archived.pageCount}/${archived.pageCount}`).first()).toBeVisible();
  await page.waitForTimeout(800);
  progressRequests.length = 0;

  await page.keyboard.press('ArrowRight');
  // Collection end page should not add a phantom page to the page count.
  await expect(page.getByText(`${archived.pageCount}/${archived.pageCount}`).first()).toBeVisible();
  await expect(page.getByText(next.title).first()).toBeVisible();
  await page.keyboard.press('ArrowRight');

  await expect.poll(() => page.url(), { timeout: 10_000 }).toContain(`id=${next.id}`);
  await expect(page.getByAltText('页面 1').first()).toBeVisible();
  await expect(page.getByText(`1/${next.pageCount}`).first()).toBeVisible();
  await expect(page.getByText(`第 1 页，共 ${next.pageCount} 页`).first()).toBeVisible();

  await page.waitForTimeout(800);
  // 切换后不能再向旧归档写入进度，也不能向新归档写入多余进度。
  expect(progressRequests.filter((url) => url.includes(archived.id))).toHaveLength(0);
  expect(progressRequests.length).toBeLessThanOrEqual(1);
  for (const write of progressRequests) {
    expect(write).toMatch(new RegExp(`/${next.id}/progress/1$`));
  }
});

test('阅读器在缺少ID或归档不存在时展示可返回的错误态', async ({ page }) => {
  await page.goto('/reader');
  await expect(page.getByText('缺少归档ID参数').first()).toBeVisible();

  await page.goto('/reader?id=missing-archive-id');
  await expect(page.getByText('获取归档页面失败').first()).toBeVisible({ timeout: 10_000 });
  const back = page.getByRole('link', { name: '返回详情页' }).first();
  await expect(back).toBeVisible();
  await expect(back).toHaveAttribute('href', '/archive?id=missing-archive-id');
});
