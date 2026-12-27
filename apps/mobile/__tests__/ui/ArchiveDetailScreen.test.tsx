import React from 'react';
import {Alert} from 'react-native';
import {act, fireEvent, screen, waitFor} from '@testing-library/react-native';

import {ArchiveDetailScreen} from '../../src/screens/ArchiveDetailScreen';
import {useOfflineArchiveStore} from '../../src/stores/offlineArchiveStore';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGoBack = jest.fn();
const mockNavigate = jest.fn();
const mockPush = jest.fn();
const mockFetchArchiveMetadata = jest.fn();
const mockFetchArchiveRelated = jest.fn();
const mockFetchArchiveFiles = jest.fn();
const mockFetchTankoubonsForArchive = jest.fn();
const mockFetchArchiveDownloadParts = jest.fn();
const mockSetArchiveFavorite = jest.fn();
const mockMarkArchiveAsRead = jest.fn();
const mockMarkArchiveAsNew = jest.fn();
const mockDeleteArchive = jest.fn();
const mockUpdateArchiveMetadata = jest.fn();
const mockFetchMetadataPlugins = jest.fn();

jest.mock('@react-navigation/native', () => ({
  useFocusEffect: (callback: () => void | (() => void)) => {
    const ReactLib = require('react');
    ReactLib.useEffect(callback, [callback]);
  },
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({
    user: {isAdmin: true, username: 'admin'},
    status: 'authenticated',
    activeServer: {id: 'server-1', name: 'Home NAS', baseUrl: 'https://lanlu.test'},
    isOffline: false,
  }),
}));

jest.mock('../../src/auth/session', () => ({
  getSession: jest.fn(() => Promise.resolve({server: 'https://lanlu.test', token: 'token'})),
}));

jest.mock('../../src/api/client', () => {
  const actual = jest.requireActual('../../src/api/client');
  return {
    ...actual,
    buildAuthorizedAssetImageSource: jest.fn(() => Promise.resolve(undefined)),
    buildAuthorizedImageSourceForSession: jest.fn(() => ({uri: 'https://lanlu.test/asset'})),
  };
});

jest.mock('../../src/api/lanlu', () => {
  const actual = jest.requireActual('../../src/api/lanlu');
  return {
    ...actual,
    fetchArchiveMetadata: (...args: unknown[]) => mockFetchArchiveMetadata(...args),
    fetchArchiveRelated: (...args: unknown[]) => mockFetchArchiveRelated(...args),
    fetchArchiveFiles: (...args: unknown[]) => mockFetchArchiveFiles(...args),
    fetchTankoubonsForArchive: (...args: unknown[]) => mockFetchTankoubonsForArchive(...args),
    fetchArchiveDownloadParts: (...args: unknown[]) => mockFetchArchiveDownloadParts(...args),
    setArchiveFavorite: (...args: unknown[]) => mockSetArchiveFavorite(...args),
    markArchiveAsRead: (...args: unknown[]) => mockMarkArchiveAsRead(...args),
    markArchiveAsNew: (...args: unknown[]) => mockMarkArchiveAsNew(...args),
    deleteArchive: (...args: unknown[]) => mockDeleteArchive(...args),
    updateArchiveMetadata: (...args: unknown[]) => mockUpdateArchiveMetadata(...args),
    fetchMetadataPlugins: (...args: unknown[]) => mockFetchMetadataPlugins(...args),
  };
});

const archive = {
  arcid: '101',
  title: 'Frieren',
  filename: 'frieren.zip',
  description: 'A wandering elf mage.',
  pagecount: 12,
  progress: 4,
  isnew: true,
  isfavorite: false,
  tags: ['fantasy', 'adventure'],
};

const metadata = {
  arcid: '101',
  title: 'Frieren',
  filename: 'frieren.zip',
  description: 'A wandering elf mage.',
  pagecount: 12,
  progress: 4,
  isnew: true,
  isfavorite: false,
  tags: ['fantasy', 'adventure'],
  assets: {cover: {id: 1}},
};

const relatedArchive = {
  arcid: '202',
  title: 'Berserk',
  pagecount: 20,
};

const collection = {
  tankoubon_id: 'c1',
  title: 'Fantasy Shelf',
};

const navigation = {
  goBack: mockGoBack,
  navigate: mockNavigate,
  push: mockPush,
} as any;

function renderDetail(params: Record<string, unknown> = {}) {
  return renderWithProviders(
    <ArchiveDetailScreen
      navigation={navigation}
      route={{
        key: 'archive-detail',
        name: 'ArchiveDetail',
        params: {archiveId: '101', archive, ...params},
      } as any}
    />,
  );
}

beforeEach(() => {
  jest.clearAllMocks();
  useOfflineArchiveStore.setState({archives: {}, lastServerId: null});
  mockFetchArchiveMetadata.mockResolvedValue(metadata);
  mockFetchArchiveRelated.mockResolvedValue([relatedArchive]);
  mockFetchArchiveFiles.mockResolvedValue([
    {id: '1', path: '/pages/1.jpg', type: 'image'},
    {id: '2', path: '/pages/2.jpg', type: 'image'},
  ]);
  mockFetchTankoubonsForArchive.mockResolvedValue([collection]);
  mockFetchArchiveDownloadParts.mockResolvedValue([{name: 'part1', url: 'https://lanlu.test/download/part1'}]);
  mockSetArchiveFavorite.mockResolvedValue(undefined);
  mockMarkArchiveAsRead.mockResolvedValue(undefined);
  mockMarkArchiveAsNew.mockResolvedValue(undefined);
  mockDeleteArchive.mockResolvedValue(undefined);
  mockUpdateArchiveMetadata.mockResolvedValue(undefined);
  mockFetchMetadataPlugins.mockResolvedValue([]);
});

test('loads archive metadata and toggles favorite state', async () => {
  await renderDetail();

  expect(await screen.findByText('A wandering elf mage.')).toBeOnTheScreen();
  expect(screen.getByText('Continue Reading')).toBeOnTheScreen();
  expect(mockFetchArchiveMetadata).toHaveBeenCalledWith('101', 'en');

  await fireEvent.press(screen.getByRole('button', {name: 'Favorite'}));
  await waitFor(() =>
    expect(mockSetArchiveFavorite).toHaveBeenCalledWith(
      expect.objectContaining({arcid: '101'}),
      true,
    ),
  );
  expect(screen.getByRole('button', {name: 'Favorited'})).toBeOnTheScreen();
});

test('navigates to reader, tag search, related archive and collection', async () => {
  await renderDetail();
  await screen.findByText('A wandering elf mage.');

  await fireEvent.press(screen.getByText('Continue Reading'));
  expect(mockNavigate).toHaveBeenCalledWith('Reader', {
    archiveId: '101',
    initialPage: 4,
    tankoubonId: undefined,
    children: undefined,
    childIndex: undefined,
  });

  await fireEvent.press(screen.getByText('fantasy'));
  expect(mockNavigate).toHaveBeenCalledWith('Main', {
    screen: 'Home',
    params: {q: 'fantasy'},
  });

  await fireEvent.press(screen.getByText('Berserk'));
  expect(mockPush).toHaveBeenCalledWith('ArchiveDetail', {
    archiveId: '202',
    archive: relatedArchive,
  });

  await fireEvent.press(screen.getByText('Fantasy Shelf'));
  expect(mockPush).toHaveBeenCalledWith('TankoubonDetail', {
    tankoubonId: 'c1',
    tankoubon: collection,
  });
});

test('opens the action menu for download, read status and delete', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderDetail();
  await screen.findByText('A wandering elf mage.');

  await fireEvent.press(screen.getByRole('button', {name: 'More'}));
  expect(await screen.findByText('Download')).toBeOnTheScreen();

  await fireEvent.press(screen.getByText('Download'));
  await waitFor(() =>
    expect(alertSpy).toHaveBeenCalledWith(
      'Download',
      'https://lanlu.test/download/part1',
    ),
  );

  await fireEvent.press(screen.getByRole('button', {name: 'More'}));
  await fireEvent.press(await screen.findByText('Mark as read'));
  await waitFor(() => expect(mockMarkArchiveAsRead).toHaveBeenCalledWith('101'));
  expect(screen.queryByText('Mark as read')).toBeNull();
  expect(screen.getByText('Mark as new')).toBeOnTheScreen();

  await fireEvent.press(screen.getByRole('button', {name: 'More'}));
  await fireEvent.press(await screen.findByText('Mark as new'));
  await waitFor(() => expect(mockMarkArchiveAsNew).toHaveBeenCalledWith('101'));
  expect(screen.queryByText('Mark as new')).toBeNull();
  expect(screen.getByText('Mark as read')).toBeOnTheScreen();

  await fireEvent.press(screen.getByRole('button', {name: 'More'}));
  await fireEvent.press(await screen.findByText('Delete'));
  expect(alertSpy).toHaveBeenCalledWith(
    'Delete archive',
    'Delete "Frieren"? This cannot be undone.',
    expect.any(Array),
  );
  const buttons = alertSpy.mock.calls[alertSpy.mock.calls.length - 1][2] as Array<{
    style?: string;
    onPress?: () => Promise<void> | void;
  }>;
  const destructive = buttons.find(button => button.style === 'destructive');
  await act(async () => {
    await destructive?.onPress?.();
  });
  expect(mockDeleteArchive).toHaveBeenCalledWith('101');
  expect(mockGoBack).toHaveBeenCalled();
  alertSpy.mockRestore();
});

test('edits metadata in the edit dialog and saves', async () => {
  await renderDetail();
  await screen.findByText('A wandering elf mage.');

  await fireEvent.press(screen.getByRole('button', {name: 'More'}));
  await fireEvent.press(await screen.findByText('Edit'));

  const titleInput = await screen.findByDisplayValue('Frieren');
  await fireEvent.changeText(titleInput, 'Frieren: Beyond Journey');
  await fireEvent.press(screen.getByText('Save'));

  await waitFor(() =>
    expect(mockUpdateArchiveMetadata).toHaveBeenCalledWith('101', {
      title: 'Frieren: Beyond Journey',
      type: 0,
      description: 'A wandering elf mage.',
      tags: ['fantasy', 'adventure'],
      assets: {cover: 1},
    }),
  );
});

test('opens reader from the inline page preview', async () => {
  await renderDetail();
  expect(await screen.findByText('Pages (2)')).toBeOnTheScreen();

  await fireEvent.press(screen.getByText('2'));
  expect(mockNavigate).toHaveBeenCalledWith('Reader', {
    archiveId: '101',
    initialPage: 2,
    tankoubonId: undefined,
    children: undefined,
    childIndex: undefined,
  });
});
