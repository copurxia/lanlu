import { createTrackedEffect } from 'solid-js';
import { useLocation } from '@solidjs/router';
import { updateNavigationHistory } from '@/lib/utils/navigation';

export function RouteHistoryTracker() {
  const location = useLocation();

  createTrackedEffect(() => {
    const current = location.pathname;
    if (!current) return;
    const search = typeof window !== 'undefined' ? window.location.search : '';
    updateNavigationHistory(search ? current + search : current);
  });

  return null;
}
