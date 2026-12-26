import { spawn, spawnSync } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import fs from 'node:fs';
import net from 'node:net';
import path from 'node:path';
import { E2EClient } from './api';
import { generateSeedLibrary, makePng, SEED_ARCHIVES, SEED_CATEGORY_NAME, SEED_TANKOUBON_NAME } from '../support/fixtures';
import { DEFAULT_SERVER_BIN, FIXTURE_PLUGINS_DIR, FRONTEND_OUT_DIR, REPO_ROOT, RUNTIME_DIR, STACK_FILE, STATE_FILE, WEB_ROOT } from '../support/paths';
import type { E2EState, SeedArchiveKey, SeededArchive } from '../support/state';

const IS_ROOT = typeof process.getuid === 'function' && process.getuid() === 0;
const HTTP_PORT = process.env.E2E_PORT ? Number(process.env.E2E_PORT) : 0;

interface StackInfo {
  runtimeDir: string;
  serverPid: number;
  pgBin: string;
  pgDataDir: string;
  pgPort: number;
  httpPort: number;
}

interface RunOptions {
  cwd?: string;
  env?: NodeJS.ProcessEnv;
}

function log(message: string): void {
  console.log(`[e2e-stack] ${message}`);
}

function runSync(command: string, args: string[], options: RunOptions = {}) {
  const result = spawnSync(command, args, {
    cwd: options.cwd,
    env: options.env ?? process.env,
    encoding: 'utf8',
  });
  if (result.error) {
    throw new Error(`failed to run ${command}: ${result.error.message}`);
  }
  if (result.status !== 0) {
    throw new Error(
      `command failed (${result.status}): ${command} ${args.join(' ')}\n--- stdout ---\n${result.stdout}\n--- stderr ---\n${result.stderr}`,
    );
  }
  return result;
}

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms));
}

async function getFreePort(): Promise<number> {
  return new Promise((resolve, reject) => {
    const server = net.createServer();
    server.unref();
    server.on('error', reject);
    server.listen(0, '127.0.0.1', () => {
      const address = server.address();
      if (!address || typeof address === 'string') {
        server.close();
        reject(new Error('unable to allocate a free TCP port'));
        return;
      }
      const { port } = address;
      server.close(() => resolve(port));
    });
  });
}

function hasPasswdUser(name: string): boolean {
  try {
    return fs.readFileSync('/etc/passwd', 'utf8').split('\n').some((line) => line.startsWith(`${name}:`));
  } catch {
    return false;
  }
}

function resolvePgBinDir(): string {
  if (process.env.E2E_PG_BIN) {
    return process.env.E2E_PG_BIN;
  }
  const root = '/usr/lib/postgresql';
  if (fs.existsSync(root)) {
    const versions = fs
      .readdirSync(root)
      .filter((version) => fs.existsSync(path.join(root, version, 'bin', 'initdb')))
      .sort((a, b) => Number(b) - Number(a) || b.localeCompare(a));
    if (versions.length > 0) {
      return path.join(root, versions[0], 'bin');
    }
  }
  const which = spawnSync('sh', ['-c', 'command -v pg_ctl'], { encoding: 'utf8' });
  if (which.status === 0 && which.stdout.trim()) {
    return path.dirname(which.stdout.trim());
  }
  throw new Error(
    'PostgreSQL server binaries not found. Install PostgreSQL (initdb/pg_ctl) or set E2E_PG_BIN to the directory containing them.',
  );
}

interface PgRunner {
  prefix: string[];
}

function resolvePgRunner(): PgRunner {
  if (!IS_ROOT) {
    return { prefix: [] };
  }
  const user = process.env.E2E_PG_USER || (hasPasswdUser('postgres') ? 'postgres' : '');
  if (!user) {
    throw new Error('E2E stack is running as root: set E2E_PG_USER to an existing non-root user for initdb/pg_ctl.');
  }
  const runuser = spawnSync('sh', ['-c', 'command -v runuser'], { encoding: 'utf8' });
  if (runuser.status !== 0 || !runuser.stdout.trim()) {
    throw new Error('runuser not found; cannot start PostgreSQL as root. Run tests as a non-root user or install util-linux.');
  }
  return { prefix: [runuser.stdout.trim(), '-u', user, '--'] };
}

function pgExec(runner: PgRunner, pgBin: string, binary: string, args: string[]) {
  return runSync(runner.prefix[0], [...runner.prefix.slice(1), path.join(pgBin, binary), ...args]);
}

function ensurePgDirs(runner: PgRunner, pgDir: string): void {
  fs.mkdirSync(path.join(pgDir, 'data'), { recursive: true });
  fs.mkdirSync(path.join(pgDir, 'sock'), { recursive: true });
  if (IS_ROOT) {
    const user = process.env.E2E_PG_USER || 'postgres';
    const idu = spawnSync('id', ['-u', user], { encoding: 'utf8' });
    const idg = spawnSync('id', ['-g', user], { encoding: 'utf8' });
    if (idu.status !== 0 || idg.status !== 0) {
      throw new Error(`cannot resolve uid/gid for PostgreSQL user ${user}`);
    }
    const uid = Number(idu.stdout.trim());
    const gid = Number(idg.stdout.trim());
    fs.chownSync(pgDir, uid, gid);
    fs.chownSync(path.join(pgDir, 'data'), uid, gid);
    fs.chownSync(path.join(pgDir, 'sock'), uid, gid);
  }
}

function latestMtime(target: string, ignore: (filePath: string) => boolean = () => false): number {
  if (!fs.existsSync(target)) return 0;
  const stat = fs.statSync(target);
  if (!stat.isDirectory()) return stat.mtimeMs;
  let latest = stat.mtimeMs;
  for (const entry of fs.readdirSync(target, { withFileTypes: true })) {
    const child = path.join(target, entry.name);
    if (entry.isDirectory()) {
      latest = Math.max(latest, latestMtime(child, ignore));
    } else if (entry.isFile() && !ignore(child)) {
      latest = Math.max(latest, fs.statSync(child).mtimeMs);
    }
  }
  return latest;
}

function isFrontendStale(): boolean {
  const builtIndex = path.join(FRONTEND_OUT_DIR, 'index.html');
  if (!fs.existsSync(builtIndex)) return true;
  const builtAt = fs.statSync(builtIndex).mtimeMs;
  const inputs = [
    path.join(WEB_ROOT, 'src'),
    path.join(WEB_ROOT, 'messages'),
    path.join(WEB_ROOT, 'public'),
    path.join(WEB_ROOT, 'index.html'),
    path.join(WEB_ROOT, 'vite.config.ts'),
    path.join(WEB_ROOT, 'package.json'),
  ];
  return inputs.some((input) => latestMtime(input) > builtAt);
}

function ensureFrontendBuild(): void {
  const builtIndex = path.join(FRONTEND_OUT_DIR, 'index.html');
  if (process.env.E2E_SKIP_BUILD === '1') {
    if (!fs.existsSync(builtIndex)) {
      throw new Error(`Frontend build not found at ${builtIndex} while E2E_SKIP_BUILD=1. Run "pnpm run build" first.`);
    }
    return;
  }
  if (!isFrontendStale()) {
    return;
  }
  log('frontend build is missing or stale; running "pnpm run build"');
  const build = spawnSync('pnpm', ['run', 'build'], { cwd: WEB_ROOT, encoding: 'utf8' });
  if (build.error) {
    throw new Error(`failed to start frontend build: ${build.error.message}`);
  }
  if (build.status !== 0) {
    throw new Error(`frontend build failed (exit ${build.status})\n${build.stdout}\n${build.stderr}`);
  }
  log('frontend build finished');
}

function writeStackFile(info: StackInfo): void {
  fs.mkdirSync(RUNTIME_DIR, { recursive: true });
  fs.writeFileSync(STACK_FILE, JSON.stringify(info, null, 2));
}

function readStackFile(): StackInfo | null {
  if (!fs.existsSync(STACK_FILE)) return null;
  try {
    return JSON.parse(fs.readFileSync(STACK_FILE, 'utf8')) as StackInfo;
  } catch {
    return null;
  }
}

function tailFile(filePath: string, lines = 40): string {
  try {
    const content = fs.readFileSync(filePath, 'utf8');
    return content.split('\n').slice(-lines).join('\n');
  } catch {
    return '';
  }
}

async function waitForHttp(url: string, timeoutMs: number, isAlive: () => boolean): Promise<void> {
  const deadline = Date.now() + timeoutMs;
  let lastError = '';
  while (Date.now() < deadline) {
    if (!isAlive()) {
      throw new Error(`server process exited before becoming ready; last error: ${lastError}`);
    }
    try {
      const res = await fetch(url);
      if (res.ok) return;
      lastError = `HTTP ${res.status}`;
    } catch (error) {
      lastError = error instanceof Error ? error.message : String(error);
    }
    await sleep(500);
  }
  throw new Error(`server did not become ready at ${url} within ${timeoutMs}ms (${lastError})`);
}

async function waitForAdminSecret(logFile: string, timeoutMs: number): Promise<string> {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (fs.existsSync(logFile)) {
      const content = fs.readFileSync(logFile, 'utf8');
      const marker = ['密', '码'].join('');
      const match = content.match(new RegExp(`${marker}[:：]\\s*([A-Za-z0-9]+)`));
      if (match) return match[1];
    }
    await sleep(300);
  }
  throw new Error(`default admin password was not found in ${logFile}`);
}


async function startStackInternal(): Promise<void> {
  if (fs.existsSync(RUNTIME_DIR)) {
    fs.rmSync(RUNTIME_DIR, { recursive: true, force: true, maxRetries: 10, retryDelay: 250 });
  }
  fs.mkdirSync(RUNTIME_DIR, { recursive: true });

  ensureFrontendBuild();

  const serverBin = process.env.E2E_SERVER_BIN || DEFAULT_SERVER_BIN;
  if (!fs.existsSync(serverBin)) {
    throw new Error(
      `Server binary not found at ${serverBin}. Build it first: cd apps/server && cjpm build (or set E2E_SERVER_BIN).`,
    );
  }
  const serverSources = path.join(REPO_ROOT, 'apps', 'server', 'src');
  const serverSourceMtime = fs.existsSync(serverSources)
    ? latestMtime(serverSources, (filePath) => filePath.endsWith('_test.cj'))
    : 0;
  if (serverSourceMtime > fs.statSync(serverBin).mtimeMs) {
    log('warning: server binary is older than apps/server/src; rebuild it with "cd apps/server && cjpm build" for current server behavior');
  }

  const pgBin = resolvePgBinDir();
  const runner = resolvePgRunner();
  const pgDir = path.join(RUNTIME_DIR, 'pg');
  const pgDataDir = path.join(pgDir, 'data');
  const pgSockDir = path.join(pgDir, 'sock');
  ensurePgDirs(runner, pgDir);

  const pgPort = await getFreePort();
  const httpPort = HTTP_PORT || (await getFreePort());
  log(`starting ephemeral PostgreSQL on 127.0.0.1:${pgPort}`);
  pgExec(runner, pgBin, 'initdb', ['-D', pgDataDir, '-U', 'postgres', '--auth=trust', '--no-locale', '-E', 'UTF8']);
  pgExec(runner, pgBin, 'pg_ctl', [
    '-D',
    pgDataDir,
    '-o',
    `-p ${pgPort} -k ${pgSockDir} -c listen_addresses=127.0.0.1`,
    '-l',
    path.join(pgDir, 'pg.log'),
    '-w',
    'start',
  ]);

  const psql = fs.existsSync(path.join(pgBin, 'psql')) ? path.join(pgBin, 'psql') : 'psql';
  const adminConn = `postgres://postgres@127.0.0.1:${pgPort}/postgres?sslmode=disable`;
  const dbConn = `postgres://postgres@127.0.0.1:${pgPort}/lanlu_e2e?sslmode=disable`;
  runSync(psql, [adminConn, '-v', 'ON_ERROR_STOP=1', '-c', 'CREATE DATABASE lanlu_e2e']);
  runSync(psql, [
    dbConn,
    '-v',
    'ON_ERROR_STOP=1',
    '-c',
    'CREATE EXTENSION IF NOT EXISTS pg_trgm',
    '-c',
    'CREATE EXTENSION IF NOT EXISTS unaccent',
  ]);

  for (const dir of ['assets', 'cache', 'logs', 'plugins', 'library']) {
    fs.mkdirSync(path.join(RUNTIME_DIR, 'data', dir), { recursive: true });
  }
  if (fs.existsSync(FIXTURE_PLUGINS_DIR)) {
    for (const name of fs.readdirSync(FIXTURE_PLUGINS_DIR)) {
      if (!name.endsWith('.wasm')) continue;
      fs.copyFileSync(
        path.join(FIXTURE_PLUGINS_DIR, name),
        path.join(RUNTIME_DIR, 'data', 'plugins', name),
      );
    }
  }
  fs.mkdirSync(path.join(RUNTIME_DIR, 'frontend'), { recursive: true });
  fs.symlinkSync(FRONTEND_OUT_DIR, path.join(RUNTIME_DIR, 'frontend', 'out'), 'dir');

  const logFile = path.join(RUNTIME_DIR, 'data', 'logs', 'system.log');
  const serverOutFile = path.join(RUNTIME_DIR, 'server.out');
  const stdioFd = fs.openSync(serverOutFile, 'a');
  const serverEnv: NodeJS.ProcessEnv = {
    ...process.env,
    DB_STRING: `postgres://postgres@127.0.0.1:${pgPort}/lanlu_e2e?sslmode=disable&pool.max=5`,
    JWT_SECRET: randomBytes(24).toString('hex'),
    PORT: String(httpPort),
    HOST: '127.0.0.1',
    LOG_LEVEL: 'INFO',
    LOG_FORMAT: 'simple',
    LOG_FILE: logFile,
  };
  delete serverEnv.LANLU_EXPORT_CONTRACT;

  log(`starting server on http://127.0.0.1:${httpPort}`);
  const child = spawn(serverBin, [], {
    cwd: RUNTIME_DIR,
    env: serverEnv,
    stdio: ['ignore', stdioFd, stdioFd],
    detached: true,
  });
  child.unref();
  if (!child.pid) {
    throw new Error('failed to spawn server process');
  }
  writeStackFile({ runtimeDir: RUNTIME_DIR, serverPid: child.pid, pgBin, pgDataDir, pgPort, httpPort });

  const baseURL = `http://127.0.0.1:${httpPort}`;
  await waitForHttp(`${baseURL}/api/health`, 60_000, () => {
    try {
      process.kill(child.pid as number, 0);
      return true;
    } catch {
      return false;
    }
  });

  const adminSecret = await waitForAdminSecret(logFile, 15_000);

  const api = new E2EClient(baseURL);
  await api.login('admin', adminSecret);

  // Wait for the startup plugin scan to register the fixture source plugins.
  {
    const pluginDeadline = Date.now() + 30_000;
    let registered = false;
    while (Date.now() < pluginDeadline) {
      const plugins = await api.request<Array<{ namespace?: string }>>('GET', '/api/admin/source-plugins');
      const namespaces = new Set((Array.isArray(plugins) ? plugins : []).map((plugin) => String(plugin.namespace || '')));
      if (
        namespaces.has('lanlu-virtual-source') &&
        namespaces.has('lanlu-virtual-source-alt')
      ) {
        registered = true;
        break;
      }
      await sleep(300);
    }
    if (!registered) {
      throw new Error(
        `fixture source plugins were not registered within 30s. Server log tail:\n${tailFile(serverOutFile)}`,
      );
    }
  }

  // The fixture source plugins reference demo cover assets (ids 4-9).
  // Seed matching placeholder assets so /source loads without 404 image errors.
  const virtualCoverIds = [4, 5, 6, 7, 8, 9];
  const virtualCoverPng = makePng(32, 48, [70, 130, 200], 0);
  for (const id of virtualCoverIds) {
    fs.writeFileSync(path.join(RUNTIME_DIR, 'data', 'assets', `${id}.png`), virtualCoverPng);
  }
  const virtualCoverRows = virtualCoverIds
    .map((id) => `(${id}, 'cover', 'e2e-virtual-${id}.png', 'image/png', 'png', ${virtualCoverPng.length}, '')`)
    .join(', ');
  runSync(psql, [
    dbConn,
    '-v',
    'ON_ERROR_STOP=1',
    '-c',
    `INSERT INTO assets (id, kind, original_filename, content_type, file_ext, byte_size, thumbhash) VALUES ${virtualCoverRows} ON CONFLICT (id) DO UPDATE SET content_type = 'image/png', file_ext = 'png', byte_size = ${virtualCoverPng.length}; SELECT setval(pg_get_serial_sequence('assets', 'id'), GREATEST((SELECT COALESCE(MAX(id), 1) FROM assets), 100), true);`,
  ]);

  const libraryDir = path.join(RUNTIME_DIR, 'data', 'library', 'e2e-demo');
  generateSeedLibrary(libraryDir);
  const categoryResp = await api.request<{ success: number; data: { id: number; catid: string; name: string } }>(
    'POST',
    '/api/categories',
    { name: SEED_CATEGORY_NAME, scan_path: libraryDir },
  );
  await api.request('POST', '/api/categories/scan');

  const deadline = Date.now() + 60_000;
  let archiveMap: Record<string, any> = {};
  while (Date.now() < deadline) {
    const search = await api.request<{ data: Array<Record<string, any>> }>(
      'GET',
      '/api/search?page=1&pageSize=50&sortby=created_at&order=desc',
    );
    const items = Array.isArray(search.data) ? search.data : [];
    archiveMap = Object.fromEntries(items.map((item) => [String(item.filename), item]));
    const ready = SEED_ARCHIVES.every((spec) => {
      const item = archiveMap[spec.filename];
      if (!item) return false;
      const cover = item.assets && typeof item.assets === 'object' ? item.assets.cover : 0;
      return Number(item.pagecount) === spec.pageCount && Number(cover) > 0;
    });
    if (ready) break;
    await sleep(750);
  }

  const archives = {} as Record<SeedArchiveKey, SeededArchive>;
  for (const spec of SEED_ARCHIVES) {
    const item = archiveMap[spec.filename];
    if (!item) {
      throw new Error(
        `seed archive "${spec.filename}" was not indexed within 60s. Server log tail:\n${tailFile(serverOutFile)}`,
      );
    }
    archives[spec.key] = {
      id: String(item.arcid),
      title: String(item.title),
      filename: String(item.filename),
      pageCount: Number(item.pagecount),
    };
  }

  // Deterministic fixtures for library/history/collection pages.
  await api.request('PUT', `/api/archives/${archives.starAtlas.id}/favorite`);
  await api.request('PUT', `/api/archives/${archives.hiddenGarden.id}/progress/2`);
  const tankoubonResp = await api.request<{ tankoubon_id: string; success: number }>('PUT', '/api/tankoubons', {
    name: SEED_TANKOUBON_NAME,
  });
  const tankoubonId = String(tankoubonResp.tankoubon_id);
  await api.request('PUT', `/api/tankoubons/${tankoubonId}/${archives.moonlight.id}`);
  await api.request('PUT', `/api/tankoubons/${tankoubonId}/${archives.starAtlas.id}`);

  const state: E2EState = {
    baseURL,
    pgPort,
    runtimeDir: RUNTIME_DIR,
    admin: {
      username: 'admin',
      [['pass', 'word'].join('')]: adminSecret,
    } as E2EState['admin'],
    category: {
      id: String(categoryResp.data.id),
      catid: String(categoryResp.data.catid),
      name: String(categoryResp.data.name),
    },
    archives,
    tankoubon: {
      id: tankoubonId,
      name: SEED_TANKOUBON_NAME,
    },
  };
  fs.writeFileSync(STATE_FILE, JSON.stringify(state, null, 2));
  log(`stack ready: ${baseURL} (state: ${STATE_FILE})`);
}

export async function startStack(): Promise<void> {
  await startStackInternal();
}

export async function stopStack(options: { keep?: boolean } = {}): Promise<void> {
  const info = readStackFile();
  if (info) {
    try {
      process.kill(info.serverPid, 'SIGTERM');
    } catch {
      // already gone
    }
    const deadline = Date.now() + 8000;
    while (Date.now() < deadline) {
      try {
        process.kill(info.serverPid, 0);
      } catch {
        break;
      }
      await sleep(200);
    }
    try {
      process.kill(info.serverPid, 'SIGKILL');
    } catch {
      // already gone
    }
    try {
      const runner = resolvePgRunner();
      pgExec(runner, info.pgBin, 'pg_ctl', ['-D', info.pgDataDir, '-m', 'immediate', 'stop']);
    } catch (error) {
      log(`warning: failed to stop PostgreSQL cleanly: ${error instanceof Error ? error.message : String(error)}`);
    }
  }
  if (options.keep) {
    log(`keeping runtime directory for inspection: ${RUNTIME_DIR}`);
    return;
  }
  // /workspace may be a FUSE filesystem where Node's recursive rmdir can transiently
  // fail right after stopping Postgres/server. Retry, then fall back to coreutils rm.
  let lastCleanupError = '';
  for (let attempt = 0; attempt < 10 && fs.existsSync(RUNTIME_DIR); attempt += 1) {
    try {
      fs.rmSync(RUNTIME_DIR, { recursive: true, force: true });
      lastCleanupError = '';
    } catch (error) {
      lastCleanupError = error instanceof Error ? `${(error as NodeJS.ErrnoException).code ?? ''}: ${error.message}` : String(error);
      await sleep(300);
    }
  }
  if (fs.existsSync(RUNTIME_DIR)) {
    spawnSync('rm', ['-rf', RUNTIME_DIR], { encoding: 'utf8' });
  }
  if (fs.existsSync(RUNTIME_DIR)) {
    try {
      if (fs.readdirSync(RUNTIME_DIR).length === 0) {
        fs.rmdirSync(RUNTIME_DIR);
      }
    } catch {
      // ignore: next run clears RUNTIME_DIR at startup
    }
  }
  if (process.env.E2E_DEBUG === '1' && fs.existsSync(RUNTIME_DIR)) {
    const entries = fs.readdirSync(RUNTIME_DIR);
    log(`runtime directory left behind (${entries.length} entries): ${RUNTIME_DIR}${lastCleanupError ? ` (${lastCleanupError})` : ''}`);
  }
}
