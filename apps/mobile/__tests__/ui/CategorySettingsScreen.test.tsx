import React from 'react';
import {Alert} from 'react-native';
import {fireEvent, screen, waitFor} from '@testing-library/react-native';

import {CategorySettingsScreen} from '../../src/screens/CategorySettingsScreen';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGoBack = jest.fn();
const mockFetchCategories = jest.fn();
const mockListPlugins = jest.fn();
const mockCreateCategory = jest.fn();
const mockUpdateCategory = jest.fn();
const mockDeleteCategory = jest.fn();
const mockScanCategory = jest.fn();
const mockScanMediaLibrary = jest.fn();

jest.mock('@react-navigation/native', () => ({
  useNavigation: () => ({goBack: mockGoBack}),
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({isOffline: false}),
}));

jest.mock('../../src/api/admin', () => ({
  adminFetchCategories: (...args: unknown[]) => mockFetchCategories(...args),
  adminListPlugins: (...args: unknown[]) => mockListPlugins(...args),
  createCategory: (...args: unknown[]) => mockCreateCategory(...args),
  updateCategory: (...args: unknown[]) => mockUpdateCategory(...args),
  deleteCategory: (...args: unknown[]) => mockDeleteCategory(...args),
  scanCategory: (...args: unknown[]) => mockScanCategory(...args),
  scanMediaLibrary: (...args: unknown[]) => mockScanMediaLibrary(...args),
}));

const categories = [
  {
    catid: 'cat-1',
    name: 'Manga',
    description: 'Japanese comics',
    enabled: true,
    archive_count: 12,
    sort_order: 1,
  },
  {
    catid: 'cat-2',
    name: 'Magazines',
    enabled: false,
    archive_count: 3,
  },
];

beforeEach(() => {
  jest.clearAllMocks();
  mockFetchCategories.mockResolvedValue(categories);
  mockListPlugins.mockResolvedValue({
    data: {
      plugins: [
        {namespace: 'meta', name: 'Metadata Plugin', plugin_type: 'metadata'},
        {namespace: 'downloader', name: 'Downloader', plugin_type: 'download'},
      ],
    },
  });
  mockCreateCategory.mockResolvedValue(undefined);
  mockUpdateCategory.mockResolvedValue(undefined);
  mockDeleteCategory.mockResolvedValue(undefined);
  mockScanCategory.mockResolvedValue(undefined);
  mockScanMediaLibrary.mockResolvedValue(undefined);
});

test('lists categories and filters by status and search text', async () => {
  await renderWithProviders(<CategorySettingsScreen />);

  expect(await screen.findByText('Manga')).toBeOnTheScreen();
  expect(screen.getByText('12 archives')).toBeOnTheScreen();
  expect(screen.getByText('Magazines')).toBeOnTheScreen();

  await fireEvent.press(screen.getByRole('button', {name: 'Disabled'}));
  expect(screen.queryByText('Manga')).not.toBeOnTheScreen();
  expect(screen.getByText('Magazines')).toBeOnTheScreen();

  await fireEvent.press(screen.getByRole('button', {name: 'All'}));
  expect(screen.getByText('Manga')).toBeOnTheScreen();
  await fireEvent.changeText(screen.getByPlaceholderText('Search...'), 'mag');
  expect(screen.queryByText('Manga')).not.toBeOnTheScreen();
  expect(screen.getByText('Magazines')).toBeOnTheScreen();
});

test('creates a category with scan path and metadata plugin', async () => {
  await renderWithProviders(<CategorySettingsScreen />);
  await screen.findByText('Manga');

  await fireEvent.press(screen.getByRole('button', {name: 'Add'}));
  expect(await screen.findByText('Add')).toBeOnTheScreen();
  await fireEvent.changeText(screen.getByLabelText('Name'), 'Books');
  await fireEvent.changeText(
    screen.getByLabelText('Description'),
    'Book archive',
  );
  await fireEvent.changeText(screen.getByLabelText('Sort order'), '5');
  await fireEvent.changeText(screen.getByLabelText('Scan path'), '/books');
  await fireEvent.press(
    screen.getByRole('button', {name: 'Metadata Plugin'}),
  );
  await fireEvent.press(screen.getByRole('button', {name: 'Create'}));

  await waitFor(() =>
    expect(mockCreateCategory).toHaveBeenCalledWith({
      name: 'Books',
      description: 'Book archive',
      sort_order: 5,
      enabled: true,
      scan_path: '/books',
      plugins: ['meta'],
    }),
  );
  await waitFor(() => expect(mockFetchCategories).toHaveBeenCalledTimes(2));
  await waitFor(() => expect(screen.queryByLabelText('Scan path')).toBeNull());
});

test('edits, scans, and deletes a category', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<CategorySettingsScreen />);
  await screen.findByText('Manga');

  await fireEvent.press(screen.getByText('Manga'));
  expect(await screen.findByText('Edit')).toBeOnTheScreen();
  await fireEvent.changeText(
    screen.getByLabelText('Name'),
    'Manga Updated',
  );
  await fireEvent.press(screen.getByRole('button', {name: 'Save'}));
  await waitFor(() =>
    expect(mockUpdateCategory).toHaveBeenCalledWith(
      'cat-1',
      expect.objectContaining({
        name: 'Manga Updated',
        description: 'Japanese comics',
        sort_order: 1,
        enabled: true,
      }),
    ),
  );
  await waitFor(() =>
    expect(screen.queryByText('Edit')).not.toBeOnTheScreen(),
  );

  await fireEvent.press(screen.getAllByRole('button', {name: 'Scan'})[0]);
  await waitFor(() => expect(mockScanCategory).toHaveBeenCalledWith('cat-1'));
  expect(alertSpy).toHaveBeenCalledWith('Success', 'Scan');

  await fireEvent.press(screen.getByRole('button', {name: 'Scan all'}));
  await waitFor(() => expect(mockScanMediaLibrary).toHaveBeenCalledTimes(1));

  await fireEvent.press(screen.getAllByRole('button', {name: 'Delete'})[0]);
  const deleteCall = alertSpy.mock.calls.find(call => call[0] === 'Delete');
  expect(deleteCall?.[1]).toBe('Delete category "Manga"?');
  const confirm = deleteCall?.[2]?.find(button => button.style === 'destructive');
  expect(confirm).toBeDefined();
  confirm?.onPress?.();
  await waitFor(() =>
    expect(mockDeleteCategory).toHaveBeenCalledWith('cat-1'),
  );
  alertSpy.mockRestore();
});
