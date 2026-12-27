import React from 'react';
import {Alert} from 'react-native';
import {act, fireEvent, screen, waitFor} from '@testing-library/react-native';

import {TankoubonDetailScreen} from '../../src/screens/TankoubonDetailScreen';
import {getStoredStringSync, removeStoredValueSync} from '../../src/storage/mmkv';
import {useOfflineTankoubonStore} from '../../src/stores/offlineTankoubonStore';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGoBack = jest.fn();
const mockNavigate = jest.fn();
const mockPush = jest.fn();
const mockFetchTankoubonMetadata = jest.fn();
const mockFetchTankoubonRelated = jest.fn();
const mockSearchArchives = jest.fn();
const mockSetTankoubonFavorite = jest.fn();
const mockDeleteTankoubon = jest.fn();
const mockUpdateTankoubonMetadata = jest.fn();
const mockAddArchiveToTankoubon = jest.fn();
const mockFetchMetadataPlugins = jest.fn();
const mockUploadMetadataAsset = jest.fn();

jest.mock('@react-navigation/native', () => ({
  useNavigation: () => ({navigate: mockNavigate, goBack: mockGoBack, push: mockPush}),
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({
    user: {isAdmin: true, username: 'admin'},
    status: 'authenticated',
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
    fetchTankoubonMetadata: (...args: unknown[]) => mockFetchTankoubonMetadata(...args),
    fetchTankoubonRelated: (...args: unknown[]) => mockFetchTankoubonRelated(...args),
    searchArchives: (...args: unknown[]) => mockSearchArchives(...args),
    setTankoubonFavorite: (...args: unknown[]) => mockSetTankoubonFavorite(...args),
    deleteTankoubon: (...args: unknown[]) => mockDeleteTankoubon(...args),
    updateTankoubonMetadata: (...args: unknown[]) => mockUpdateTankoubonMetadata(...args),
    addArchiveToTankoubon: (...args: unknown[]) => mockAddArchiveToTankoubon(...args),
    fetchMetadataPlugins: (...args: unknown[]) => mockFetchMetadataPlugins(...args),
    uploadMetadataAsset: (...args: unknown[]) => mockUploadMetadataAsset(...args),
  };
});

const archives = [
  {arcid: '101', title: 'Frieren', pagecount: 12, isfavorite: false},
  {arcid: '202', title: 'Berserk', pagecount: 20, isfavorite: false},
];

const metadata = {
  tankoubon_id: 'c1',
  title: 'Fantasy Shelf',
  description: 'Best fantasy.',
  pagecount: 32,
  progress: 0,
  isfavorite: false,
  tags: ['fantasy'],
  assets: {},
};

const related = [
  {tankoubon_id: 'c2', title: 'Sci-Fi Shelf', description: 'Space stories.'},
];

const searchCandidate = {
  arcid: '303',
  title: 'Claymore',
  pagecount: 18,
};

const navigation = {
  goBack: mockGoBack,
  navigate: mockNavigate,
  push: mockPush,
} as any;

function renderDetail(params: Record<string, unknown> = {}) {
  return renderWithProviders(
    <TankoubonDetailScreen
      navigation={navigation}
      route={{
        key: 'tankoubon-detail',
        name: 'TankoubonDetail',
        params: {tankoubonId: 'c1', tankoubon: metadata, ...params},
      } as any}
    />,
  );
}

beforeEach(() => {
  jest.clearAllMocks();
  removeStoredValueSync('tankoubon_view_mode');
  useOfflineTankoubonStore.setState({tankoubons: {}, lastServerId: null});
  mockFetchTankoubonMetadata.mockResolvedValue(metadata);
  mockFetchTankoubonRelated.mockResolvedValue(related);
  mockSearchArchives.mockImplementation(async (params: any) => {
    if (params?.tankoubon_id) {
      return {data: archives, recordsFiltered: 2, recordsTotal: 2};
    }
    return {
      data: [archives[1], searchCandidate],
      recordsFiltered: 2,
      recordsTotal: 2,
    };
  });
  mockSetTankoubonFavorite.mockResolvedValue(undefined);
  mockDeleteTankoubon.mockResolvedValue(undefined);
  mockUpdateTankoubonMetadata.mockResolvedValue(undefined);
  mockAddArchiveToTankoubon.mockResolvedValue(undefined);
  mockFetchMetadataPlugins.mockResolvedValue([]);
  mockUploadMetadataAsset.mockResolvedValue(1);
});

test('loads collection details, starts reading and opens a member archive', async () => {
  await renderDetail();

  expect(await screen.findByText('Best fantasy.')).toBeOnTheScreen();
  expect(screen.getByText('Start Reading')).toBeOnTheScreen();
  expect(mockFetchTankoubonMetadata).toHaveBeenCalledWith('c1', 'en');
  expect(await screen.findByText('Frieren')).toBeOnTheScreen();

  await fireEvent.press(screen.getByText('Start Reading'));
  await waitFor(() =>
    expect(mockPush).toHaveBeenCalledWith('Reader', {
      archiveId: '101',
      tankoubonId: 'c1',
      children: ['101', '202'],
      childIndex: 0,
    }),
  );

  await fireEvent.press(screen.getByText('Frieren'));
  expect(mockPush).toHaveBeenCalledWith('ArchiveDetail', {
    archiveId: '101',
    archive: archives[0],
    tankoubonId: 'c1',
    children: ['101', '202'],
    childIndex: 0,
  });

  await fireEvent.press(screen.getByText('fantasy'));
  expect(mockNavigate).toHaveBeenCalledWith('Main', {
    screen: 'Home',
    params: {q: 'fantasy'},
  });

  await fireEvent.press(screen.getByText('Sci-Fi Shelf'));
  expect(mockPush).toHaveBeenCalledWith('TankoubonDetail', {
    tankoubonId: 'c2',
    tankoubon: related[0],
  });
});

test('toggles favorite and persists the grid/list view mode', async () => {
  await renderDetail();
  await screen.findByText('Best fantasy.');

  await fireEvent.press(screen.getByRole('button', {name: 'Favorite'}));
  await waitFor(() =>
    expect(mockSetTankoubonFavorite).toHaveBeenCalledWith('c1', true),
  );

  const toggle = screen.getByRole('button', {name: 'Grid'});
  await fireEvent.press(toggle);
  expect(screen.getByRole('button', {name: 'List'})).toBeOnTheScreen();
  expect(getStoredStringSync('tankoubon_view_mode')).toBe('grid');
});

test('filters member archives and resets the filter', async () => {
  await renderDetail();
  await screen.findByText('Frieren');

  const input = screen.getByPlaceholderText('Filter archives...');
  await fireEvent.changeText(input, 'bers');
  expect(screen.getByText('Berserk')).toBeOnTheScreen();
  expect(screen.queryByText('Frieren')).toBeNull();

  await fireEvent.changeText(input, 'zzz');
  expect(screen.getByText('No archives match your filter.')).toBeOnTheScreen();
  await fireEvent.press(screen.getByText('Reset'));
  expect(screen.getByText('Frieren')).toBeOnTheScreen();
});

test('adds a searched archive through the add dialog', async () => {
  await renderDetail();
  await screen.findByText('Frieren');

  await fireEvent.press(screen.getByRole('button', {name: 'More'}));
  await fireEvent.press(await screen.findByText('Add to collection'));

  const searchInput = await screen.findByPlaceholderText('Search archives...');
  await fireEvent.changeText(searchInput, 'cla');
  await fireEvent.press(screen.getByText('Search'));

  expect(await screen.findByText('Claymore')).toBeOnTheScreen();
  expect(screen.queryByText('✓')).toBeNull();

  await fireEvent.press(screen.getByText('Claymore'));
  expect(screen.getByText('✓')).toBeOnTheScreen();

  const listLoadsBeforeAdd = mockSearchArchives.mock.calls.filter(
    ([params]) => params?.tankoubon_id === 'c1',
  ).length;
  await fireEvent.press(screen.getByText('Add selected (1)'));

  await waitFor(() =>
    expect(mockAddArchiveToTankoubon).toHaveBeenCalledWith('c1', '303'),
  );
  await waitFor(() =>
    expect(screen.queryByPlaceholderText('Search archives...')).toBeNull(),
  );
  await waitFor(() =>
    expect(
      mockSearchArchives.mock.calls.filter(
        ([params]) => params?.tankoubon_id === 'c1',
      ).length,
    ).toBeGreaterThan(listLoadsBeforeAdd),
  );
});

test('edits collection metadata and deletes after confirmation', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderDetail();
  await screen.findByText('Best fantasy.');

  await fireEvent.press(screen.getByRole('button', {name: 'More'}));
  await fireEvent.press(await screen.findByText('Edit'));

  const nameInput = await screen.findByDisplayValue('Fantasy Shelf');
  await fireEvent.changeText(nameInput, 'Epic Shelf');
  await fireEvent.press(screen.getByText('Save'));

  await waitFor(() =>
    expect(mockUpdateTankoubonMetadata).toHaveBeenCalledWith('c1', {
      title: 'Epic Shelf',
      type: 1,
      description: 'Best fantasy.',
      tags: ['fantasy'],
      assets: undefined,
    }),
  );

  await fireEvent.press(screen.getByRole('button', {name: 'More'}));
  await fireEvent.press(await screen.findByText('Delete'));
  expect(alertSpy).toHaveBeenCalledWith(
    'Delete collection',
    'Delete this collection and its metadata? Archives will not be deleted.',
    expect.any(Array),
  );
  const buttons = alertSpy.mock.calls[alertSpy.mock.calls.length - 1][2] as Array<{
    style?: string;
    onPress?: () => Promise<void> | void;
  }>;
  await act(async () => {
    await buttons.find(button => button.style === 'destructive')?.onPress?.();
  });
  expect(mockDeleteTankoubon).toHaveBeenCalledWith('c1');
  expect(mockGoBack).toHaveBeenCalled();
  alertSpy.mockRestore();
});
