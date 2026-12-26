import { test as base, expect } from '@playwright/test';
import { readState } from './state';

export const test = base.extend({
  // eslint-disable-next-line no-empty-pattern -- Playwright fixture functions must destructure their first argument
  baseURL: async ({}, use) => {
    await use(readState().baseURL);
  },
});

export { expect };
