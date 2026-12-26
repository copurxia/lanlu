import path from 'node:path';
import { fileURLToPath } from 'node:url';

const HERE = path.dirname(fileURLToPath(import.meta.url));

export const E2E_ROOT = path.resolve(HERE, '..');
export const WEB_ROOT = path.resolve(E2E_ROOT, '..');
export const REPO_ROOT = path.resolve(WEB_ROOT, '..', '..');

export const RUNTIME_DIR = process.env.E2E_RUNTIME_DIR
  ? path.resolve(process.env.E2E_RUNTIME_DIR)
  : path.join(E2E_ROOT, '.runtime');

export const STATE_FILE = path.join(RUNTIME_DIR, 'state.json');
export const STACK_FILE = path.join(RUNTIME_DIR, 'stack.json');
export const STORAGE_STATE_FILE = path.join(RUNTIME_DIR, 'storage-state.json');

export const FIXTURE_PLUGINS_DIR = path.join(E2E_ROOT, 'fixtures', 'plugins');

export const FRONTEND_OUT_DIR = path.join(WEB_ROOT, 'out');
export const DEFAULT_SERVER_BIN = path.join(REPO_ROOT, 'apps', 'server', 'target', 'release', 'bin', 'main');
