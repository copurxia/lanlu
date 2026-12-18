import type { ParentComponent } from 'solid-js';
import { Header } from '@/components/layout/Header';
import { ServerInfoProvider } from '@/contexts/ServerInfoContext';

const HeaderLayout: ParentComponent = (props) => {
  return (
    <ServerInfoProvider>
      <Header />
      {props.children}
    </ServerInfoProvider>
  );
};

export default HeaderLayout;
