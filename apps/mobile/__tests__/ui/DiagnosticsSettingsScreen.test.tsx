import React from 'react';
import {Share} from 'react-native';
import {fireEvent, screen, waitFor} from '@testing-library/react-native';

import {DiagnosticsSettingsScreen} from '../../src/screens/DiagnosticsSettingsScreen';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGoBack = jest.fn();
const mockGetDiagnosticLog = jest.fn();
const mockGetPerformanceLog = jest.fn();
const mockClearDiagnosticLog = jest.fn();
const mockClearPerformanceLog = jest.fn();
const mockShareLocalTextFile = jest.fn();

jest.mock('@react-navigation/native', () => ({
  useNavigation: () => ({goBack: mockGoBack}),
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({isOffline: false}),
}));

jest.mock('../../src/storage/diagnostics', () => ({
  getDiagnosticLog: (...args: unknown[]) => mockGetDiagnosticLog(...args),
  getPerformanceLog: (...args: unknown[]) => mockGetPerformanceLog(...args),
  clearDiagnosticLog: (...args: unknown[]) => mockClearDiagnosticLog(...args),
  clearPerformanceLog: (...args: unknown[]) => mockClearPerformanceLog(...args),
}));

jest.mock('../../src/native/LanluMediaProxy', () => ({
  shareLocalTextFile: (...args: unknown[]) => mockShareLocalTextFile(...args),
}));

beforeEach(() => {
  jest.clearAllMocks();
  mockGetDiagnosticLog.mockResolvedValue('diagnostic line');
  mockGetPerformanceLog.mockResolvedValue('performance line');
  mockClearDiagnosticLog.mockResolvedValue(undefined);
  mockClearPerformanceLog.mockResolvedValue(undefined);
  mockShareLocalTextFile.mockResolvedValue(undefined);
});

test('opens the diagnostics log sheet and clears logs', async () => {
  await renderWithProviders(<DiagnosticsSettingsScreen />);

  expect(screen.getByText('Diagnostics')).toBeOnTheScreen();
  await fireEvent.press(screen.getByRole('button', {name: 'View logs'}));

  expect(
    await screen.findByText('performance line\n\ndiagnostic line'),
  ).toBeOnTheScreen();

  await fireEvent.press(screen.getByRole('button', {name: 'Clear logs'}));

  await waitFor(() => expect(mockClearDiagnosticLog).toHaveBeenCalledTimes(1));
  expect(mockClearPerformanceLog).toHaveBeenCalledTimes(1);
  expect(await screen.findByText('No diagnostic logs yet.')).toBeOnTheScreen();
});

test('shares the combined diagnostics bundle', async () => {
  const shareSpy = jest.spyOn(Share, 'share').mockResolvedValue({} as any);
  await renderWithProviders(<DiagnosticsSettingsScreen />);

  await fireEvent.press(
    screen.getByRole('button', {name: 'Share log file'}),
  );

  await waitFor(() =>
    expect(mockShareLocalTextFile).toHaveBeenCalledWith(
      'performance line\n\ndiagnostic line',
      'log',
      'lanlu-diagnostics',
      'Diagnostics',
    ),
  );
  expect(shareSpy).toHaveBeenCalledWith({
    title: 'Diagnostics',
    message: 'performance line\n\ndiagnostic line',
  });
  shareSpy.mockRestore();
});
