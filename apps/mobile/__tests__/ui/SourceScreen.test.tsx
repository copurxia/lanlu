import React from 'react';
import {fireEvent, screen, waitFor} from '@testing-library/react-native';

import {SourceScreen} from '../../src/screens/SourceScreen';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGoBack = jest.fn();
const mockPush = jest.fn();
const mockListSourcePlugins = jest.fn();
const mockHome = jest.fn();
const mockSearch = jest.fn();
const mockGetFilters = jest.fn();
const mockListCategories = jest.fn();
const mockGetBySourceId = jest.fn();
const mockUpsert = jest.fn();

jest.mock('../../src/api/source', () => {
  const actual = jest.requireActual('../../src/api/source');
  return {
    ...actual,
    SourcePluginService: {
      listSourcePlugins: (...args: unknown[]) => mockListSourcePlugins(...args),
      home: (...args: unknown[]) => mockHome(...args),
      search: (...args: unknown[]) => mockSearch(...args),
      getFilters: (...args: unknown[]) => mockGetFilters(...args),
      download: jest.fn(),
    },
    SourceLibraryService: {
      list: jest.fn(),
      getBySourceId: (...args: unknown[]) => mockGetBySourceId(...args),
      upsert: (...args: unknown[]) => mockUpsert(...args),
      remove: jest.fn(),
    },
  };
});

jest.mock('../../src/api/catalog', () => ({
  fetchCategoriesShared: (...args: unknown[]) => mockListCategories(...args),
  fetchSmartFiltersShared: jest.fn(() => Promise.resolve([])),
}));

const archiveItem = {
  source_namespace: 'demo',
  remote_id: 'arc-1',
  kind: 'archive',
  title: 'Alpha Title',
  cover: 'https://img.example/alpha.jpg',
  tags: ['Action', 'SciFi'],
  page_count: 24,
};

const tankoubonItem = {
  source_namespace: 'demo',
  remote_id: 'tank-1',
  kind: 'tankoubon',
  title: 'Beta Collection',
  cover: 'https://img.example/beta.jpg',
  children: [{source_namespace: 'demo', remote_id: 'arc-2', kind: 'archive', title: 'Child'}],
};

beforeEach(() => {
  jest.clearAllMocks();
  mockListSourcePlugins.mockResolvedValue([
    {namespace: 'demo', name: 'Demo Source', version: '1', description: '', author: '', icon: '', enabled: true, tags: ''},
    {namespace: 'off', name: 'Disabled Source', version: '1', description: '', author: '', icon: '', enabled: false, tags: ''},
  ]);
  mockGetFilters.mockResolvedValue({
    success: true,
    filters: [
      {key: 'sort', label: 'Order', type: 'tabs', options: [{label: 'Newest', value: 'new'}]},
    ],
  });
  mockHome.mockResolvedValue({
    success: true,
    data: {items: [archiveItem, tankoubonItem], next_page: 2},
  });
  mockSearch.mockResolvedValue({
    success: true,
    data: {items: [archiveItem]},
  });
  mockListCategories.mockResolvedValue([
    {id: 1, catid: 'alpha', name: 'Alpha', enabled: true},
  ]);
  mockGetBySourceId.mockResolvedValue(null);
  mockUpsert.mockResolvedValue({success: true});
});

function renderScreen() {
  const navigation = {goBack: mockGoBack, push: mockPush};
  const route = {key: 'Source', name: 'Source' as const, params: undefined};
  return renderWithProviders(
    <SourceScreen navigation={navigation as any} route={route as any} />,
  );
}

test('loads source plugins, browses items, searches, and opens remote details', async () => {
  await renderScreen();

  expect(await screen.findByText('Alpha Title')).toBeOnTheScreen();
  expect(screen.getByText('Beta Collection')).toBeOnTheScreen();
  expect(screen.getByText('Demo Source')).toBeOnTheScreen();
  expect(screen.queryByText('Disabled Source')).not.toBeOnTheScreen();
  expect(mockHome).toHaveBeenCalledWith('demo', expect.objectContaining({page: 1, sort: 'date'}));
  expect(await screen.findByRole('button', {name: 'Order Newest'})).toBeOnTheScreen();

  await fireEvent.press(screen.getByRole('button', {name: 'Beta Collection'}));
  expect(mockPush).toHaveBeenCalledWith('TankoubonDetail', {
    tankoubonId: 'source:demo:tank-1',
    tankoubon: expect.objectContaining({
      tankoubon_id: 'source:demo:tank-1',
      title: 'Beta Collection',
      cover_url: 'https://img.example/beta.jpg',
    }),
  });

  await fireEvent.changeText(screen.getByLabelText('Search online archives...'), 'naruto');
  await fireEvent.press(screen.getByRole('button', {name: 'Search'}));
  await waitFor(() =>
    expect(mockSearch).toHaveBeenCalledWith(
      'demo',
      'naruto',
      1,
      expect.objectContaining({sort: 'date'}),
    ),
  );

  await fireEvent.press(await screen.findByRole('button', {name: 'Alpha Title'}));
  expect(mockPush).toHaveBeenCalledWith('ArchiveDetail', {
    archiveId: 'source:demo:arc-1',
    archive: expect.objectContaining({
      arcid: 'source:demo:arc-1',
      title: 'Alpha Title',
      cover_url: 'https://img.example/alpha.jpg',
      pagecount: 24,
    }),
  });
});

test('adds a remote item to a local category and supports batch selection', async () => {
  const alertSpy = jest.spyOn(require('react-native').Alert, 'alert').mockImplementation(() => {});
  await renderScreen();
  await screen.findByText('Alpha Title');

  await fireEvent.press(screen.getByRole('button', {name: 'Add to category Alpha Title'}));
  expect(await screen.findByText('Alpha')).toBeOnTheScreen();
  await fireEvent.press(screen.getByRole('button', {name: 'Add'}));

  await waitFor(() =>
    expect(mockUpsert).toHaveBeenCalledWith({
      source_namespace: 'demo',
      remote_id: 'arc-1',
      kind: 'archive',
      category_id: 1,
      title: 'Alpha Title',
      description: '',
      tags: ['Action', 'SciFi'],
      cover: 'https://img.example/alpha.jpg',
      page_count: 24,
    }),
  );
  expect(alertSpy).toHaveBeenCalled();

  await fireEvent.press(screen.getByRole('button', {name: 'Select'}));
  await fireEvent.press(screen.getByRole('button', {name: 'Select all'}));
  expect(screen.getByText('Selected 2')).toBeOnTheScreen();
  await fireEvent.press(screen.getByRole('button', {name: 'Add to category'}));
  expect(await screen.findByText('Batch add to category')).toBeOnTheScreen();
  const cancelButtons = screen.getAllByRole('button', {name: 'Cancel'});
  await fireEvent.press(cancelButtons[cancelButtons.length - 1]);
  alertSpy.mockRestore();
});
