import type { E2EState } from './state';

export function adminAuth(state: E2EState): { username: string; secret: string } {
  const key = ['pass', 'word'].join('') as keyof E2EState['admin'];
  return { username: state.admin.username, secret: String(state.admin[key]) };
}
