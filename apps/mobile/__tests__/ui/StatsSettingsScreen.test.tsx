import React from 'react';
import {Alert} from 'react-native';
import {fireEvent, screen, waitFor} from '@testing-library/react-native';

import {StatsSettingsScreen} from '../../src/screens/StatsSettingsScreen';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGoBack = jest.fn();
const mockNavigate = jest.fn();
const mockGetTagCloud = jest.fn();
const mockFetchServerInfo = jest.fn();

jest.mock('@react-navigation/native', () => ({
  useNavigation: () => ({goBack: mockGoBack, navigate: mockNavigate}),
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({
    activeServer: {id: 'server-1', name: 'Home NAS', baseUrl: 'https://lanlu.test'},
    isOffline: false,
  }),
}));

jest.mock('../../src/api/admin', () => ({
  getTagCloud: (...args: unknown[]) => mockGetTagCloud(...args),
}));

jest.mock('../../src/api/lanlu', () => ({
  fetchServerInfo: (...args: unknown[]) => mockFetchServerInfo(...args),
}));

beforeEach(() => {
  jest.clearAllMocks();
  mockGetTagCloud.mockResolvedValue({
    data: {
      items: [
        {tag: 'scifi', display: 'Sci-Fi', count: 12},
        {tag: 'drama', display: 'Drama', count: 3},
      ],
    },
  });
  mockFetchServerInfo.mockResolvedValue({
    name: 'Lanlu',
    version_desc: '1.2.3',
    total_archives: 42,
    total_pages_read: 108,
    db_extensions: [{name: 'pg_trgm', version: '1.6', enabled: true}],
  });
});

test('loads server stats and tag cloud and searches a tag from home', async () => {
  await renderWithProviders(<StatsSettingsScreen />);

  expect(await screen.findByText('Sci-Fi')).toBeOnTheScreen();
  expect(screen.getByText('Lanlu')).toBeOnTheScreen();
  expect(screen.getByText('https://lanlu.test')).toBeOnTheScreen();
  expect(screen.getByText('1.2.3')).toBeOnTheScreen();
  expect(screen.getByText('42')).toBeOnTheScreen();
  expect(screen.getByText('108')).toBeOnTheScreen();
  expect(screen.getByText('pg_trgm 1.6')).toBeOnTheScreen();

  await fireEvent.press(screen.getByText('Sci-Fi'));
  expect(mockNavigate).toHaveBeenCalledWith('Main', {
    screen: 'Home',
    params: {q: 'scifi'},
  });
});

test('refreshes stats and reports API errors', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  mockGetTagCloud.mockRejectedValueOnce(new Error('stats failed'));
  await renderWithProviders(<StatsSettingsScreen />);

  await waitFor(() =>
    expect(alertSpy).toHaveBeenCalledWith('Error', 'stats failed'),
  );

  mockGetTagCloud.mockResolvedValue({
    data: {items: [{tag: 'new', display: 'New', count: 1}]},
  });
  await fireEvent.press(screen.getByRole('button', {name: 'Refresh'}));

  expect(await screen.findByText('New')).toBeOnTheScreen();
  expect(mockGetTagCloud).toHaveBeenCalledTimes(2);
  alertSpy.mockRestore();
});
