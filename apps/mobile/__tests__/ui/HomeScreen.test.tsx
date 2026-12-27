import React from 'react';
import {Alert} from 'react-native';
import {act, fireEvent, screen, waitFor} from '@testing-library/react-native';

import {HomeScreen} from '../../src/screens/HomeScreen';
import {removeStoredValueSync} from '../../src/storage/mmkv';
import {useOfflineFeedStore} from '../../src/stores/offlineFeedStore';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockNavigate = jest.fn();
const mockPush = jest.fn();
const mockSearchArchives = jest.fn();
const mockFetchDiscover = jest.fn();
const mockFetchTagAutocomplete = jest.fn();
const mockFetchCategoriesShared = jest.fn();
const mockFetchSmartFiltersShared = jest.fn();
const mockSetArchiveFavorite = jest.fn();
const mockSetTankoubonFavorite = jest.fn();
const mockMarkArchiveAsRead = jest.fn();
const mockMarkArchiveAsNew = jest.fn();
const mockDeleteArchive = jest.fn();
const mockDeleteTankoubon = jest.fn();
const mockFetchArchiveDownloadParts = jest.fn();
const mockRunMetadataPlugin = jest.fn();
const mockUpdateArchiveMetadata = jest.fn();
const mockUpdateTankoubonMetadata = jest.fn();
const mockFetchTankoubonMetadata = jest.fn();
const mockFetchArchiveFiles = jest.fn();

jest.mock('@react-navigation/native', () => ({
  useNavigation: () => ({navigate: mockNavigate, push: mockPush}),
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

jest.mock('../../src/debug/errorBridge', () => ({
  reportDebug: jest.fn(),
}));

jest.mock('../../src/storage/diagnostics', () => {
  const actual = jest.requireActual('../../src/storage/diagnostics');
  return {
    ...actual,
    appendDiagnosticLog: jest.fn(() => Promise.resolve()),
  };
});

jest.mock('../../src/native/LanluMediaProxy', () => ({
  createProxiedMediaUrl: jest.fn(() => Promise.resolve(null)),
}));

jest.mock('../../src/api/client', () => {
  const actual = jest.requireActual('../../src/api/client');
  return {
    ...actual,
    buildAuthorizedAssetImageSource: jest.fn(() => Promise.resolve(undefined)),
    buildAuthorizedImageSource: jest.fn(() => Promise.resolve(undefined)),
  };
});

jest.mock('../../src/api/catalog', () => ({
  fetchCategoriesShared: (...args: unknown[]) => mockFetchCategoriesShared(...args),
  fetchSmartFiltersShared: (...args: unknown[]) => mockFetchSmartFiltersShared(...args),
}));

jest.mock('../../src/api/lanlu', () => {
  const actual = jest.requireActual('../../src/api/lanlu');
  return {
    ...actual,
    searchArchives: (...args: unknown[]) => mockSearchArchives(...args),
    fetchDiscover: (...args: unknown[]) => mockFetchDiscover(...args),
    fetchTagAutocomplete: (...args: unknown[]) => mockFetchTagAutocomplete(...args),
    setArchiveFavorite: (...args: unknown[]) => mockSetArchiveFavorite(...args),
    setTankoubonFavorite: (...args: unknown[]) => mockSetTankoubonFavorite(...args),
    markArchiveAsRead: (...args: unknown[]) => mockMarkArchiveAsRead(...args),
    markArchiveAsNew: (...args: unknown[]) => mockMarkArchiveAsNew(...args),
    deleteArchive: (...args: unknown[]) => mockDeleteArchive(...args),
    deleteTankoubon: (...args: unknown[]) => mockDeleteTankoubon(...args),
    fetchArchiveDownloadParts: (...args: unknown[]) => mockFetchArchiveDownloadParts(...args),
    runMetadataPlugin: (...args: unknown[]) => mockRunMetadataPlugin(...args),
    updateArchiveMetadata: (...args: unknown[]) => mockUpdateArchiveMetadata(...args),
    updateTankoubonMetadata: (...args: unknown[]) => mockUpdateTankoubonMetadata(...args),
    fetchTankoubonMetadata: (...args: unknown[]) => mockFetchTankoubonMetadata(...args),
    fetchArchiveFiles: (...args: unknown[]) => mockFetchArchiveFiles(...args),
  };
});

const frieren = {
  arcid: '101',
  title: 'Frieren',
  description: 'Elf journey',
  pagecount: 10,
  progress: 0,
  tags: '',
};
const berserk = {
  arcid: '202',
  title: 'Berserk',
  description: 'Warrior',
  pagecount: 20,
  progress: 3,
  tags: '',
};
const movie = {
  arcid: '201',
  title: 'Spirited Away',
  pagecount: 1,
  progress: 0,
  tags: '',
};
const discover = {
  arcid: '501',
  title: 'Discover One',
  pagecount: 5,
  progress: 0,
  tags: '',
};
const categories = [
  {id: 1, catid: 'cat-1', name: 'Manga', enabled: true},
  {id: 2, catid: 'cat-2', name: 'Movies', enabled: true},
];
const smartFilters = [
  {id: 7, name: 'Unread', query: 'unread$', sort_by: '_default', sort_order: 'desc'},
];

beforeEach(() => {
  jest.clearAllMocks();
  removeStoredValueSync('home_view_mode');
  useOfflineFeedStore.setState({feedCache: {}, lastServerId: null});
  mockFetchCategoriesShared.mockResolvedValue(categories);
  mockFetchSmartFiltersShared.mockResolvedValue(smartFilters);
  mockFetchDiscover.mockResolvedValue([discover]);
  mockFetchTagAutocomplete.mockResolvedValue([{value: 'fantasy', label: 'Fantasy'}]);
  mockFetchArchiveDownloadParts.mockResolvedValue([
    {name: 'part1', url: 'https://lanlu.test/download/101'},
  ]);
  mockSetArchiveFavorite.mockResolvedValue(undefined);
  mockSetTankoubonFavorite.mockResolvedValue(undefined);
  mockMarkArchiveAsRead.mockResolvedValue(undefined);
  mockMarkArchiveAsNew.mockResolvedValue(undefined);
  mockDeleteArchive.mockResolvedValue(undefined);
  mockDeleteTankoubon.mockResolvedValue(undefined);
  mockUpdateArchiveMetadata.mockResolvedValue(undefined);
  mockUpdateTankoubonMetadata.mockResolvedValue(undefined);
  mockFetchTankoubonMetadata.mockResolvedValue({tankoubon_id: 'c1', title: 'Shelf'});
  mockFetchArchiveFiles.mockResolvedValue([]);
  mockSearchArchives.mockImplementation(async (params: any) => {
    if (params?.aggregate_by === 'category') {
      return {
        data: [],
        recordsFiltered: 0,
        recordsTotal: 0,
        groups: [
          {category_id: '1', data: [frieren]},
          {category_id: '2', data: [movie]},
        ],
      };
    }
    if (params?.category_id) {
      return {data: [movie], recordsFiltered: 1, recordsTotal: 1};
    }
    if (params?.pageSize === 1 && params?.filter) {
      const all = [frieren, berserk, movie];
      return {
        data: all.filter(item => item.arcid === params.filter),
        recordsFiltered: 1,
        recordsTotal: 1,
      };
    }
    if (params?.filter) {
      return {data: [frieren], recordsFiltered: 1, recordsTotal: 1};
    }
    return {data: [frieren, berserk], recordsFiltered: 2, recordsTotal: 2};
  });
});

test('renders category rows landing and navigates to detail and reader', async () => {
  await renderWithProviders(<HomeScreen />);

  expect(await screen.findByText('Random recommendations')).toBeOnTheScreen();
  expect(await screen.findByText('Frieren')).toBeOnTheScreen();
  expect(screen.getAllByText('Manga').length).toBeGreaterThan(0);

  await fireEvent.press(screen.getByText('Frieren'));
  expect(mockNavigate).toHaveBeenCalledWith('ArchiveDetail', {
    archiveId: '101',
    archive: frieren,
  });

  await fireEvent.press(screen.getAllByText('No Cover')[0]);
  expect(mockNavigate).toHaveBeenCalledWith('Reader', {
    archiveId: '501',
    initialPage: 1,
  });

  await fireEvent.press(screen.getAllByText('Movies')[0]);
  await waitFor(() =>
    expect(mockSearchArchives).toHaveBeenCalledWith(
      expect.objectContaining({category_id: 'cat-2'}),
    ),
  );
  expect(await screen.findByText('Spirited Away')).toBeOnTheScreen();

  await fireEvent.press(screen.getByText('All'));
  expect(await screen.findByText('Random recommendations')).toBeOnTheScreen();
});

test('applies smart filter chips and searches with autocomplete suggestions', async () => {
  await renderWithProviders(<HomeScreen />);
  await screen.findByText('Random recommendations');

  await fireEvent.press(screen.getByText('Unread'));
  await waitFor(() =>
    expect(mockSearchArchives).toHaveBeenCalledWith(
      expect.objectContaining({filter: 'unread$'}),
    ),
  );

  await fireEvent.press(screen.getByText('All'));
  expect(await screen.findByText('Random recommendations')).toBeOnTheScreen();

  const input = screen.getByPlaceholderText('Search');
  await fireEvent.changeText(input, 'fan');
  expect(await screen.findByText('Fantasy')).toBeOnTheScreen();
  expect(mockFetchTagAutocomplete).toHaveBeenCalledWith('fan', 'en', 10);

  await fireEvent.press(screen.getByText('Fantasy'));
  await waitFor(() =>
    expect(mockSearchArchives).toHaveBeenCalledWith(
      expect.objectContaining({filter: 'fantasy'}),
    ),
  );

  await fireEvent.changeText(screen.getByPlaceholderText('Search'), 'berserk');
  await fireEvent.press(screen.getByRole('button', {name: 'Search'}));
  await waitFor(() =>
    expect(mockSearchArchives).toHaveBeenCalledWith(
      expect.objectContaining({filter: 'berserk'}),
    ),
  );
});

test('opens the filter drawer, applies and resets filters', async () => {
  await renderWithProviders(<HomeScreen />);
  await screen.findByText('Random recommendations');

  await fireEvent.press(screen.getByRole('button', {name: 'Filter'}));
  expect(await screen.findByText('Sort by')).toBeOnTheScreen();

  await fireEvent.press(screen.getByText('Title'));
  await fireEvent.press(screen.getByText('Ascending'));
  const switches = screen.getAllByRole('switch');
  expect(switches).toHaveLength(4);
  expect(switches[0]).not.toBeChecked();
  await fireEvent.press(switches[0]);
  expect(screen.getAllByRole('switch')[0]).toBeChecked();

  const filterTexts = screen.getAllByText('Filter');
  await fireEvent.press(filterTexts[filterTexts.length - 1]);
  await waitFor(() =>
    expect(mockSearchArchives).toHaveBeenCalledWith(
      expect.objectContaining({sortby: 'title', order: 'asc', newonly: true}),
    ),
  );

  await fireEvent.press(screen.getByRole('button', {name: 'Filter'}));
  await fireEvent.press(await screen.findByText('Reset'));
  await waitFor(() =>
    expect(mockSearchArchives).toHaveBeenCalledWith(
      expect.objectContaining({
        sortby: 'created_at',
        order: 'desc',
        newonly: false,
      }),
    ),
  );
  expect(screen.getAllByRole('switch')[0]).not.toBeChecked();
});

test('enters selection mode and runs batch actions', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<HomeScreen />);
  await screen.findByText('Frieren');

  const enterSelection = async () => {
    await fireEvent(screen.getByText('Frieren'), 'longPress');
    expect(await screen.findByText('Selected: 1')).toBeOnTheScreen();
  };

  await enterSelection();
  await fireEvent.press(screen.getByRole('button', {name: 'Favorite'}));
  await waitFor(() =>
    expect(mockSetArchiveFavorite).toHaveBeenCalledWith({arcid: '101'}, true),
  );
  await waitFor(() => expect(screen.queryByText('Selected: 1')).toBeNull());

  await enterSelection();
  await fireEvent.press(screen.getByRole('button', {name: 'Download'}));
  await waitFor(() =>
    expect(mockFetchArchiveDownloadParts).toHaveBeenCalledWith('101'),
  );
  expect(alertSpy).toHaveBeenCalledWith(
    'Download',
    'https://lanlu.test/download/101',
  );

  await enterSelection();
  await fireEvent.press(screen.getByRole('button', {name: 'Mark as read'}));
  await waitFor(() => expect(mockMarkArchiveAsRead).toHaveBeenCalledWith('101'));
  await waitFor(() => expect(screen.queryByText('Selected: 1')).toBeNull());

  await enterSelection();
  alertSpy.mockClear();
  await fireEvent.press(screen.getByRole('button', {name: 'Delete'}));
  expect(alertSpy).toHaveBeenCalledWith(
    'Delete',
    'Delete 1 selected items?',
    expect.any(Array),
  );
  const buttons = alertSpy.mock.calls[alertSpy.mock.calls.length - 1][2] as Array<{
    style?: string;
    onPress?: () => Promise<void> | void;
  }>;
  await act(async () => {
    await buttons.find(button => button.style === 'destructive')?.onPress?.();
  });
  expect(mockDeleteArchive).toHaveBeenCalledWith('101');
  await waitFor(() => expect(screen.queryByText('Selected: 1')).toBeNull());

  await enterSelection();
  await fireEvent.press(screen.getByRole('button', {name: 'Close'}));
  await waitFor(() => expect(screen.queryByText('Selected: 1')).toBeNull());
  alertSpy.mockRestore();
});

test('batch edits selected archive titles', async () => {
  await renderWithProviders(<HomeScreen />);
  await screen.findByText('Frieren');

  await fireEvent(screen.getByText('Frieren'), 'longPress');
  await screen.findByText('Selected: 1');
  await fireEvent.press(screen.getByRole('button', {name: 'Edit'}));

  expect(await screen.findByText('Batch Edit')).toBeOnTheScreen();
  await fireEvent.press(screen.getByText('Title'));
  await fireEvent.changeText(screen.getByPlaceholderText('Prefix'), 'New ');
  await fireEvent.changeText(screen.getByPlaceholderText('Suffix'), ' End');
  await fireEvent.press(screen.getByText('Apply to 1'));

  await waitFor(() =>
    expect(mockUpdateArchiveMetadata).toHaveBeenCalledWith('101', {
      title: 'New Frieren End',
      type: 0,
      description: 'Elf journey',
      tags: [],
    }),
  );
  await waitFor(() => expect(screen.queryByText('Selected: 1')).toBeNull());
});

test('cycles home view modes and uses feed card actions', async () => {
  await renderWithProviders(<HomeScreen />);
  await screen.findByText('Random recommendations');

  await fireEvent.press(screen.getByText('Rows'));
  await waitFor(() =>
    expect(mockSearchArchives).toHaveBeenCalledWith(
      expect.objectContaining({page: 1, pageSize: 20}),
    ),
  );
  expect(await screen.findByText('Frieren')).toBeOnTheScreen();
  expect(screen.getByText('Grid')).toBeOnTheScreen();

  await fireEvent.press(screen.getByText('Grid'));
  expect(screen.getByText('List')).toBeOnTheScreen();

  await fireEvent.press(screen.getByText('List'));
  expect(screen.getByText('Feed')).toBeOnTheScreen();
  expect((await screen.findAllByText('Start Reading')).length).toBeGreaterThan(0);

  await fireEvent.press(screen.getAllByRole('button', {name: 'View details'})[0]);
  expect(mockNavigate).toHaveBeenCalledWith('ArchiveDetail', {
    archiveId: '101',
    archive: frieren,
  });

  await fireEvent.press(screen.getAllByRole('button', {name: 'Favorite'})[0]);
  await waitFor(() =>
    expect(mockSetArchiveFavorite).toHaveBeenCalledWith(
      expect.objectContaining({arcid: '101'}),
      true,
    ),
  );

  await fireEvent.press(screen.getByText('Feed'));
  expect(screen.getByText('Channel')).toBeOnTheScreen();
  await fireEvent.press(screen.getAllByRole('button', {name: 'View details'})[0]);
  expect(mockNavigate).toHaveBeenCalledWith('ArchiveDetail', {
    archiveId: '101',
    archive: frieren,
  });

  await fireEvent.press(screen.getByText('Channel'));
  expect(await screen.findByText('Random recommendations')).toBeOnTheScreen();
});
