import React from 'react';
import {fireEvent, screen} from '@testing-library/react-native';

import {OverviewSettingsScreen} from '../../src/screens/OverviewSettingsScreen';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGoBack = jest.fn();

let mockAuth: {
  user: {
    id: string;
    username: string;
    isAdmin: boolean;
    createdAt?: string;
  } | null;
  activeServer: {id: string; name: string; baseUrl: string} | null;
  isOffline: boolean;
};

jest.mock('@react-navigation/native', () => ({
  useNavigation: () => ({goBack: mockGoBack}),
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => mockAuth,
}));

beforeEach(() => {
  jest.clearAllMocks();
  mockAuth = {
    user: {
      id: 'user-1',
      username: 'alice',
      isAdmin: true,
      createdAt: '2026-01-02T03:04:05.000Z',
    },
    activeServer: {id: 'server-1', name: 'Home NAS', baseUrl: 'https://lanlu.test'},
    isOffline: false,
  };
});

test('shows user and server information and navigates back', async () => {
  await renderWithProviders(<OverviewSettingsScreen />);

  expect(screen.getByText('Overview')).toBeOnTheScreen();
  expect(screen.getByText('alice')).toBeOnTheScreen();
  expect(screen.getByText('user-1')).toBeOnTheScreen();
  expect(screen.getByText('Yes')).toBeOnTheScreen();
  expect(screen.getByText('Home NAS')).toBeOnTheScreen();
  expect(screen.getByText('https://lanlu.test')).toBeOnTheScreen();

  await fireEvent.press(screen.getByRole('button'));
  expect(mockGoBack).toHaveBeenCalledTimes(1);
});

test('renders placeholder values when no user or server is active', async () => {
  mockAuth = {user: null, activeServer: null, isOffline: false};
  await renderWithProviders(<OverviewSettingsScreen />);

  expect(screen.getByText('No')).toBeOnTheScreen();
  expect(screen.getAllByText('-').length).toBeGreaterThanOrEqual(2);
  expect(screen.queryByText('Home NAS')).not.toBeOnTheScreen();
});
