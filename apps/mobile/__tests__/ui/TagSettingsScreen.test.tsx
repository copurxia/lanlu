import React from 'react';
import {Alert} from 'react-native';
import {fireEvent, screen, waitFor} from '@testing-library/react-native';

import {TagSettingsScreen} from '../../src/screens/TagSettingsScreen';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGoBack = jest.fn();
const mockListTags = jest.fn();
const mockListNamespaces = jest.fn();
const mockCreateTag = jest.fn();
const mockUpdateTag = jest.fn();
const mockDeleteTag = jest.fn();

jest.mock('@react-navigation/native', () => ({
  useNavigation: () => ({goBack: mockGoBack}),
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({isOffline: false}),
}));

jest.mock('../../src/api/admin', () => ({
  adminListTags: (...args: unknown[]) => mockListTags(...args),
  listTagNamespaces: (...args: unknown[]) => mockListNamespaces(...args),
  adminCreateTag: (...args: unknown[]) => mockCreateTag(...args),
  adminUpdateTag: (...args: unknown[]) => mockUpdateTag(...args),
  adminDeleteTag: (...args: unknown[]) => mockDeleteTag(...args),
}));

const tags = [
  {
    id: 1,
    namespace: 'genre',
    name: 'Action',
    translations: {zh: {text: '动作'}, en: {text: 'Action'}},
  },
];

beforeEach(() => {
  jest.clearAllMocks();
  mockListTags.mockResolvedValue({data: {items: tags, total: 25}});
  mockListNamespaces.mockResolvedValue({
    data: {namespaces: ['genre', 'artist']},
  });
  mockCreateTag.mockResolvedValue(undefined);
  mockUpdateTag.mockResolvedValue(undefined);
  mockDeleteTag.mockResolvedValue(undefined);
});

test('searches, filters by namespace, and paginates tags', async () => {
  await renderWithProviders(<TagSettingsScreen />);

  expect(await screen.findByText('Action')).toBeOnTheScreen();
  expect(screen.getByText('动作 / Action')).toBeOnTheScreen();
  expect(screen.getByText('Page 1 of 2')).toBeOnTheScreen();

  await fireEvent.changeText(screen.getByPlaceholderText('Search...'), 'act');
  await waitFor(() =>
    expect(mockListTags).toHaveBeenLastCalledWith({
      q: 'act',
      limit: 20,
      offset: 0,
      namespace: undefined,
    }),
  );

  await fireEvent.press(screen.getByRole('button', {name: 'artist'}));
  await waitFor(() =>
    expect(mockListTags).toHaveBeenLastCalledWith({
      q: 'act',
      limit: 20,
      offset: 0,
      namespace: 'artist',
    }),
  );

  await fireEvent.press(screen.getByRole('button', {name: 'Next'}));
  await waitFor(() =>
    expect(mockListTags).toHaveBeenLastCalledWith({
      q: 'act',
      limit: 20,
      offset: 20,
      namespace: 'artist',
    }),
  );
  expect(await screen.findByText('Page 2 of 2')).toBeOnTheScreen();
});

test('creates a tag with Chinese and English translations', async () => {
  await renderWithProviders(<TagSettingsScreen />);
  await screen.findByText('Action');

  await fireEvent.press(screen.getByRole('button', {name: 'Add'}));
  expect(await screen.findByText('Add')).toBeOnTheScreen();
  await fireEvent.changeText(screen.getByLabelText('Tags'), 'genre');
  await fireEvent.changeText(screen.getByLabelText('Name'), 'Fantasy');
  await fireEvent.changeText(screen.getByLabelText('Display name (中文)'), '奇幻');
  await fireEvent.changeText(screen.getByLabelText('Introduction (中文)'), '奇幻简介');

  await fireEvent.press(screen.getByRole('button', {name: 'English'}));
  await fireEvent.changeText(
    screen.getByLabelText('Display name (English)'),
    'Fantasy',
  );
  await fireEvent.changeText(
    screen.getByLabelText('Introduction (English)'),
    'Fantasy intro',
  );
  await fireEvent.press(screen.getByRole('button', {name: 'Create'}));

  await waitFor(() =>
    expect(mockCreateTag).toHaveBeenCalledWith({
      namespace: 'genre',
      name: 'Fantasy',
      translations: {
        zh: {text: '奇幻', intro: '奇幻简介'},
        en: {text: 'Fantasy', intro: 'Fantasy intro'},
      },
    }),
  );
  await waitFor(() => expect(screen.queryByLabelText('Tags')).toBeNull());
});

test('edits and deletes a tag', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<TagSettingsScreen />);
  await screen.findByText('Action');

  await fireEvent.press(screen.getByText('Action'));
  expect(await screen.findByText('Edit')).toBeOnTheScreen();
  await fireEvent.changeText(screen.getByLabelText('Name'), 'Adventure');
  await fireEvent.press(screen.getByRole('button', {name: 'Save'}));
  await waitFor(() =>
    expect(mockUpdateTag).toHaveBeenCalledWith(
      1,
      expect.objectContaining({namespace: 'genre', name: 'Adventure'}),
    ),
  );
  await waitFor(() =>
    expect(screen.queryByText('Edit')).not.toBeOnTheScreen(),
  );

  await fireEvent.press(screen.getByRole('button', {name: 'Delete'}));
  const deleteCall = alertSpy.mock.calls.find(call => call[0] === 'Delete');
  expect(deleteCall?.[1]).toBe('Delete tag "Action"?');
  const confirm = deleteCall?.[2]?.find(button => button.style === 'destructive');
  expect(confirm).toBeDefined();
  confirm?.onPress?.();
  await waitFor(() => expect(mockDeleteTag).toHaveBeenCalledWith(1));
  alertSpy.mockRestore();
});
