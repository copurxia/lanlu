import type { ParentComponent } from 'solid-js';
import { AppSidebarNav } from '@/components/layout/AppSidebarNav';
import { PageSidebarLayout } from '@/components/layout/PageSidebarLayout';

const SettingsLayout: ParentComponent = (props) => {
  return (
    <PageSidebarLayout sidebar={<AppSidebarNav mode="settings" />} contentClassName="pb-6">
      <div class="settings-page-content mx-auto w-full max-w-6xl space-y-6">
        {props.children}
      </div>
    </PageSidebarLayout>
  );
};

export default SettingsLayout;
