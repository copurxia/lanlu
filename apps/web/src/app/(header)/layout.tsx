import type { ParentComponent } from 'solid-js';
import { Header } from '@/components/layout/Header';
import { ServerInfoProvider } from '@/contexts/ServerInfoContext';
import { AssistantProvider } from '@/contexts/AssistantContext';
import { AssistantPanel } from '@/components/assistant/AssistantPanel';
import { AssistantFab } from '@/components/assistant/AssistantFab';

const HeaderLayout: ParentComponent = (props) => {
  return (
    <ServerInfoProvider>
      <AssistantProvider>
        <Header />
        <AssistantPanel />
        <AssistantFab />
        {props.children}
      </AssistantProvider>
    </ServerInfoProvider>
  );
};

export default HeaderLayout;
