import { promises as fs } from 'node:fs';
import path from 'node:path';

const outDir = path.resolve(process.cwd(), 'out');
const ROUTES = [
  'archive',
  'library',
  'tankoubon',
  'source',
  'login',
  'reader',
  'settings',
  'settings/auth',
  'settings/categories',
  'settings/cron',
  'settings/plugins',
  'settings/server-info',
  'settings/smart-filters',
  'settings/stats',
  'settings/system',
  'settings/tags',
  'settings/tasks',
  'settings/users',
];

const indexHtml = await fs.readFile(path.join(outDir, 'index.html'), 'utf8');

for (const route of ROUTES) {
  const dir = path.join(outDir, route);
  await fs.mkdir(dir, { recursive: true });
  await fs.writeFile(path.join(dir, 'index.html'), indexHtml);
}

// Fallback 404 page (backend serves out/404/index.html)
const notFoundDir = path.join(outDir, '404');
await fs.mkdir(notFoundDir, { recursive: true });
await fs.writeFile(path.join(notFoundDir, 'index.html'), indexHtml);
await fs.writeFile(path.join(outDir, '404.html'), indexHtml);

console.log(`Generated static route shells for ${ROUTES.length} routes in ${outDir}`);
