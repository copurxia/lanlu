import type { ParentComponent } from 'solid-js';
import { ServerInfoProvider } from '@/contexts/ServerInfoContext';

const LoginLayout: ParentComponent = (props) => {
  return <ServerInfoProvider>{props.children}</ServerInfoProvider>;
};

export default LoginLayout;
