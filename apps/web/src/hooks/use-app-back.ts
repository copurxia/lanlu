import { createTrackedEffect, untrack } from 'solid-js';
import { useNavigate, useLocation } from '@solidjs/router';
import { getStoredPath } from '@/lib/utils/navigation';

export function useAppBack() {
  const navigate = useNavigate();
  const location = useLocation();
  let currentPath = untrack(() => location.pathname) || '/';

  createTrackedEffect(() => {
    const current = location.pathname;
    if (!current) return;
    const search = typeof window !== 'undefined' ? window.location.search : '';
    currentPath = search ? current + search : current;
  });

  return (fallback: string) => {
    const lastPath = getStoredPath('last');
    if (lastPath && lastPath !== currentPath) {
      navigate(lastPath);
      return;
    }
    navigate(fallback);
  };
}
