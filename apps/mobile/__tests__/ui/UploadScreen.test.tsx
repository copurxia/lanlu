import React from 'react';
import {Alert} from 'react-native';
import {fireEvent, screen, waitFor} from '@testing-library/react-native';
import {pick} from '@react-native-documents/picker';

import {UploadScreen} from '../../src/screens/UploadScreen';
import {useUploadStore} from '../../src/stores/uploadStore';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockFetchCategories = jest.fn();
const mockPost = jest.fn();
const mockPick = pick as unknown as jest.Mock;

jest.mock('../../src/api/lanlu', () => ({
  fetchCategories: (...args: unknown[]) => mockFetchCategories(...args),
}));

jest.mock('../../src/api/client', () => {
  const actual = jest.requireActual('../../src/api/client');
  return {
    ...actual,
    apiClient: {
      post: (...args: unknown[]) => mockPost(...args),
      get: jest.fn(),
    },
  };
});

jest.mock('../../src/native/LanluMediaProxy', () => ({
  uploadLocalFileChunk: jest.fn(() => Promise.resolve(false)),
}));

beforeEach(() => {
  jest.clearAllMocks();
  useUploadStore.setState({uploadFiles: [], downloadTasks: []});
  mockFetchCategories.mockResolvedValue([
    {id: 1, name: 'Manga', enabled: true},
    {id: 2, name: 'Novels', enabled: true},
    {id: 3, name: 'Hidden', enabled: false},
  ]);
  mockPost.mockResolvedValue({data: {success: 1, job: 55}});
  mockPick.mockResolvedValue([]);
  (globalThis as any).fetch = jest
    .fn()
    .mockRejectedValue(new Error('read failed'));
});

test('selects a category and queues download URLs', async () => {
  await renderWithProviders(<UploadScreen />);
  expect(await screen.findByText('Manga')).toBeOnTheScreen();

  await fireEvent.press(screen.getByText('Manga'));
  expect(await screen.findByText('Select category')).toBeOnTheScreen();
  expect(screen.queryByText('Hidden')).not.toBeOnTheScreen();
  await fireEvent.press(screen.getByText('Novels'));
  await waitFor(() =>
    expect(screen.queryByText('Select category')).not.toBeOnTheScreen(),
  );
  expect(screen.getByText('Novels')).toBeOnTheScreen();

  await fireEvent.press(screen.getByText('Online Download'));
  const urlInput = screen.getByPlaceholderText(/Enter URLs to download/);
  await fireEvent.changeText(
    urlInput,
    'https://example.com/a.zip\nhttps://example.com/b.zip',
  );
  await fireEvent.press(screen.getByText('Start Download'));

  await waitFor(() =>
    expect(mockPost).toHaveBeenCalledWith('/api/download_url', {
      url: 'https://example.com/a.zip',
      category_id: 2,
    }),
  );
  expect(mockPost).toHaveBeenCalledWith('/api/download_url', {
    url: 'https://example.com/b.zip',
    category_id: 2,
  });
  expect(await screen.findByText('https://example.com/a.zip')).toBeOnTheScreen();
  expect(screen.getByText('https://example.com/b.zip')).toBeOnTheScreen();
  await waitFor(() =>
    expect(useUploadStore.getState().downloadTasks).toHaveLength(2),
  );
});

test('requires a category before picking files', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  mockFetchCategories.mockResolvedValue([]);
  await renderWithProviders(<UploadScreen />);
  expect(await screen.findByText('Select category')).toBeOnTheScreen();

  await fireEvent.press(screen.getByText('Tap to select archive files'));

  expect(alertSpy).toHaveBeenCalledWith('Error', 'Please select a category first');
  expect(mockPick).not.toHaveBeenCalled();
  alertSpy.mockRestore();
});

test('rejects unsupported file extensions', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  mockPick.mockResolvedValueOnce([
    {name: 'notes.txt', uri: 'file:///notes.txt', size: 12, type: 'text/plain'},
  ]);
  await renderWithProviders(<UploadScreen />);
  await screen.findByText('Manga');

  await fireEvent.press(screen.getByText('Tap to select archive files'));

  await waitFor(() =>
    expect(alertSpy).toHaveBeenCalledWith(
      'Error',
      'Unsupported file format: txt',
    ),
  );
  expect(useUploadStore.getState().uploadFiles).toHaveLength(0);
  alertSpy.mockRestore();
});

test('shows an upload error when the selected file cannot be read', async () => {
  mockPick.mockResolvedValueOnce([
    {
      name: 'book.zip',
      uri: 'file:///book.zip',
      size: 2048,
      type: 'application/zip',
    },
  ]);
  await renderWithProviders(<UploadScreen />);
  await screen.findByText('Manga');

  await fireEvent.press(screen.getByText('Tap to select archive files'));

  await waitFor(() =>
    expect(useUploadStore.getState().uploadFiles[0]?.status).toBe('error'),
  );
  expect(useUploadStore.getState().uploadFiles[0]?.error).toBe('read failed');
  expect(await screen.findByText('book.zip')).toBeOnTheScreen();
  expect(screen.getByText('read failed')).toBeOnTheScreen();
});
