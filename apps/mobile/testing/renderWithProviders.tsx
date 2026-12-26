import React from 'react';
import {SafeAreaProvider} from 'react-native-safe-area-context';
import type {Metrics} from 'react-native-safe-area-context';
import {render} from '@testing-library/react-native';

import {I18nProvider} from '../src/i18n';
import {setStoredStringSync} from '../src/storage/mmkv';
import {ThemeProvider} from '../src/theme/ThemeContext';

export const testSafeAreaMetrics: Metrics = {
  frame: {x: 0, y: 0, width: 390, height: 844},
  insets: {top: 47, left: 0, right: 0, bottom: 34},
};

export function resetUiPreferences() {
  setStoredStringSync('app-language', 'en');
  setStoredStringSync('app-theme', 'light');
}

function TestProviders({children}: {children: React.ReactNode}) {
  return (
    <SafeAreaProvider initialMetrics={testSafeAreaMetrics}>
      <ThemeProvider>
        <I18nProvider>{children}</I18nProvider>
      </ThemeProvider>
    </SafeAreaProvider>
  );
}

export async function renderWithProviders(ui: React.ReactElement) {
  resetUiPreferences();
  return render(ui, {wrapper: TestProviders});
}
