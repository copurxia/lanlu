import fs from 'node:fs';
import { STATE_FILE } from './paths';

export type SeedArchiveKey = 'moonlight' | 'starAtlas' | 'hiddenGarden';

export interface SeededArchive {
  id: string;
  title: string;
  filename: string;
  pageCount: number;
}

export interface E2EState {
  baseURL: string;
  pgPort: number;
  runtimeDir: string;
  admin: {
    username: string;
    password: string;
  };
  category: {
    id: string;
    catid: string;
    name: string;
  };
  archives: Record<SeedArchiveKey, SeededArchive>;
  tankoubon: {
    id: string;
    name: string;
  };
}

export function readState(): E2EState {
  if (!fs.existsSync(STATE_FILE)) {
    throw new Error(
      `E2E runtime state not found at ${STATE_FILE}. The stack is started by Playwright globalSetup; run "pnpm run e2e" instead of calling spec files directly.`,
    );
  }
  return JSON.parse(fs.readFileSync(STATE_FILE, 'utf8')) as E2EState;
}
