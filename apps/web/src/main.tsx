import { render } from '@solidjs/web';
import '@/app/globals.css';
import Router from '@/app/router';
import { AppProviders } from '@/app/AppProviders';
import { installChunkLoadRecovery } from '@/lib/utils/chunk-load-recovery';

installChunkLoadRecovery();

const root = document.getElementById('app');
if (!root) {
  throw new Error('Root element #app not found');
}

render(
  () => (
    <Router>
      {(props) => <AppProviders>{props.children}</AppProviders>}
    </Router>
  ),
  root
);
