import type { ParentComponent } from 'solid-js';
import { ThemeProvider } from '@/components/theme/theme-provider';
import { LanguageProvider } from '@/contexts/LanguageContext';
import { AuthProvider } from '@/contexts/AuthContext';
import { RouteHistoryTracker } from '@/components/navigation/RouteHistoryTracker';
import { FeedbackHost } from '@/components/ui/FeedbackHost';

export const AppProviders: ParentComponent = (props) => {
  return (
    <LanguageProvider>
      <AuthProvider>
        <ThemeProvider defaultTheme="system">
          <RouteHistoryTracker />
          <FeedbackHost />
          {props.children}
        </ThemeProvider>
      </AuthProvider>
    </LanguageProvider>
  );
};
