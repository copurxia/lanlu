import React from 'react';
import {Alert} from 'react-native';
import {fireEvent, screen, waitFor} from '@testing-library/react-native';

import {SettingsScreen} from '../../src/screens/SettingsScreen';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockNavigate = jest.fn();
const mockShowServerList = jest.fn();
const mockSignOut = jest.fn();
const mockFetchUserStats = jest.fn();
const mockFetchReadingTrend = jest.fn();

let mockAuth: {
  activeServer: {id: string; name: string; baseUrl: string};
  user: {username: string; isAdmin: boolean};
  showServerList: jest.Mock;
  signOut: jest.Mock;
  isOffline: boolean;
};

jest.mock('@react-navigation/native', () => ({
  useNavigation: () => ({navigate: mockNavigate}),
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => mockAuth,
}));

jest.mock('../../src/api/lanlu', () => ({
  fetchUserStats: (...args: unknown[]) => mockFetchUserStats(...args),
  fetchReadingTrend: (...args: unknown[]) => mockFetchReadingTrend(...args),
}));

jest.mock('../../src/components/DashboardStats', () => ({
  DashboardStats: ({loading}: {loading: boolean}) => {
    const ReactLib = require('react');
    const {Text} = require('react-native');
    return ReactLib.createElement(
      Text,
      null,
      loading ? 'stats-loading' : 'stats-ready',
    );
  },
}));

jest.mock('../../src/components/ReadingTrendChart', () => ({
  ReadingTrendChart: () => null,
}));

beforeEach(() => {
  jest.clearAllMocks();
  mockShowServerList.mockResolvedValue(undefined);
  mockSignOut.mockResolvedValue(undefined);
  mockFetchUserStats.mockResolvedValue({
    favoriteCount: 0,
    readCount: 0,
    totalPagesRead: 0,
    totalArchives: 0,
  });
  mockFetchReadingTrend.mockResolvedValue([]);
  mockAuth = {
    activeServer: {id: 'server-1', name: 'Home NAS', baseUrl: 'https://lanlu.test'},
    user: {username: 'alice', isAdmin: false},
    showServerList: mockShowServerList,
    signOut: mockSignOut,
    isOffline: false,
  };
});

async function renderSettings() {
  await renderWithProviders(<SettingsScreen />);
  await screen.findByText('stats-ready');
}

test('navigates to client settings screens', async () => {
  await renderSettings();

  await fireEvent.press(screen.getByLabelText('Theme'));
  expect(mockNavigate).toHaveBeenCalledWith('ThemeSettings');

  await fireEvent.press(screen.getByLabelText('Language'));
  expect(mockNavigate).toHaveBeenCalledWith('LanguageSettings');

  await fireEvent.press(screen.getByLabelText('Diagnostics'));
  expect(mockNavigate).toHaveBeenCalledWith('DiagnosticsSettings');

  expect(screen.queryByLabelText('Plugins')).not.toBeOnTheScreen();
});

test('switches the server from the account overview', async () => {
  await renderSettings();

  await fireEvent.press(screen.getByLabelText('Switch server'));

  expect(mockShowServerList).toHaveBeenCalledTimes(1);
});

test('confirms before signing out', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderSettings();

  await fireEvent.press(screen.getByLabelText('Sign out'));

  expect(alertSpy).toHaveBeenCalledTimes(1);
  const [title, message, buttons] = alertSpy.mock.calls[0];
  expect(title).toBe('Sign out');
  expect(message).toBe('Clear the session for this server?');
  expect(mockSignOut).not.toHaveBeenCalled();

  const confirm = buttons?.find(button => button.style === 'destructive');
  expect(confirm).toBeDefined();
  confirm?.onPress?.();
  await waitFor(() => expect(mockSignOut).toHaveBeenCalledTimes(1));
  alertSpy.mockRestore();
});

test('shows admin-only settings entries and navigates to them', async () => {
  mockAuth.user = {username: 'alice', isAdmin: true};
  await renderSettings();

  await fireEvent.press(screen.getByLabelText('Plugins'));

  expect(mockNavigate).toHaveBeenCalledWith('PluginSettings');
  expect(screen.getByLabelText('Users')).toBeOnTheScreen();
});
