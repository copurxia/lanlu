import React from 'react';
import {fireEvent, screen, waitFor} from '@testing-library/react-native';

import {FavoritesScreen} from '../../src/screens/FavoritesScreen';
import {useOfflineGeneralStore} from '../../src/stores/offlineGeneralStore';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockNavigate = jest.fn();
const mockGoBack = jest.fn();
const mockSearchArchives = jest.fn();

jest.mock('@react-navigation/native', () => ({
  useNavigation: () => ({navigate: mockNavigate, goBack: mockGoBack}),
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({
    activeServer: {id: 'server-1', name: 'Home NAS', baseUrl: 'https://lanlu.test'},
    isOffline: false,
  }),
}));

jest.mock('../../src/api/client', () => {
  const actual = jest.requireActual('../../src/api/client');
  return {
    ...actual,
    buildAuthorizedAssetImageSource: jest.fn(() => Promise.resolve(undefined)),
  };
});

jest.mock('../../src/api/lanlu', () => {
  const actual = jest.requireActual('../../src/api/lanlu');
  return {
    ...actual,
    searchArchives: (...args: unknown[]) => mockSearchArchives(...args),
  };
});

const favoriteItem = {
  arcid: '101',
  title: 'Frieren',
  isfavorite: true,
  favoritetime: Math.floor(Date.now() / 1000),
  pagecount: 10,
  progress: 5,
};
const historyItem = {
  arcid: '202',
  title: 'Berserk',
  favoritetime: 0,
  lastreadtime: Math.floor(Date.now() / 1000),
  pagecount: 20,
  progress: 2,
};

beforeEach(() => {
  jest.clearAllMocks();
  useOfflineGeneralStore.setState({favorites: {}});
  mockSearchArchives.mockImplementation(async (params: any) =>
    params?.favoriteonly
      ? {data: [favoriteItem], recordsFiltered: 1, recordsTotal: 1}
      : {data: [historyItem], recordsFiltered: 1, recordsTotal: 1},
  );
});

test('opens archive detail and reader from favorites', async () => {
  await renderWithProviders(<FavoritesScreen />);

  expect(await screen.findByText('Frieren')).toBeOnTheScreen();
  await fireEvent.press(screen.getByText('Frieren'));
  expect(mockNavigate).toHaveBeenCalledWith('ArchiveDetail', {
    archiveId: '101',
    archive: favoriteItem,
  });

  await fireEvent.press(screen.getByText('No Cover'));
  expect(mockNavigate).toHaveBeenCalledWith('Reader', {archiveId: '101'});
});

test('switches to history tab and loads recent reading history', async () => {
  await renderWithProviders(<FavoritesScreen />);
  await screen.findByText('Frieren');

  await fireEvent.press(screen.getByRole('button', {name: 'History'}));

  expect(await screen.findByText('Berserk')).toBeOnTheScreen();
  await waitFor(() =>
    expect(mockSearchArchives).toHaveBeenCalledWith(
      expect.objectContaining({sortby: 'lastread', page: 1}),
    ),
  );
});

test('opens and closes search, filtering items by title', async () => {
  await renderWithProviders(<FavoritesScreen />);
  await screen.findByText('Frieren');

  await fireEvent.press(screen.getByRole('button', {name: 'Search'}));
  const input = screen.getByPlaceholderText('Search favorites and history');
  await fireEvent.changeText(input, 'frier');
  expect(screen.getByText('Frieren')).toBeOnTheScreen();

  await fireEvent.changeText(input, 'not-found');
  expect(await screen.findByText('Try another search.')).toBeOnTheScreen();

  await fireEvent.press(screen.getByRole('button', {name: 'Close'}));
  expect(screen.getByRole('button', {name: 'Favorites'})).toBeOnTheScreen();
});
