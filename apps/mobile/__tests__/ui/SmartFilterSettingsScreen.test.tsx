import React from 'react';
import {Alert} from 'react-native';
import {fireEvent, screen, waitFor} from '@testing-library/react-native';

import {SmartFilterSettingsScreen} from '../../src/screens/SmartFilterSettingsScreen';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGoBack = jest.fn();
const mockListFilters = jest.fn();
const mockCreateFilter = jest.fn();
const mockUpdateFilter = jest.fn();
const mockDeleteFilter = jest.fn();
const mockToggleFilter = jest.fn();
const mockReorderFilters = jest.fn();

jest.mock('@react-navigation/native', () => ({
  useNavigation: () => ({goBack: mockGoBack}),
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({isOffline: false}),
}));

jest.mock('../../src/api/admin', () => ({
  adminListSmartFilters: (...args: unknown[]) => mockListFilters(...args),
  adminCreateSmartFilter: (...args: unknown[]) => mockCreateFilter(...args),
  adminUpdateSmartFilter: (...args: unknown[]) => mockUpdateFilter(...args),
  adminDeleteSmartFilter: (...args: unknown[]) => mockDeleteFilter(...args),
  adminToggleSmartFilter: (...args: unknown[]) => mockToggleFilter(...args),
  adminReorderSmartFilters: (...args: unknown[]) => mockReorderFilters(...args),
}));

const filters = [
  {
    id: 1,
    name: 'Recent',
    icon: 'Clock',
    query: 'lastread',
    sort_by: 'release_at',
    sort_order: '1',
    sort_order_num: 1,
    enabled: true,
    translations: {zh: {text: '最近'}, en: {text: 'Recent'}},
  },
  {id: 2, name: 'Unread', enabled: false, sort_order_num: 2},
];

beforeEach(() => {
  jest.clearAllMocks();
  mockListFilters.mockResolvedValue({data: {items: filters}});
  mockCreateFilter.mockResolvedValue(undefined);
  mockUpdateFilter.mockResolvedValue(undefined);
  mockDeleteFilter.mockResolvedValue(undefined);
  mockToggleFilter.mockResolvedValue(undefined);
  mockReorderFilters.mockResolvedValue(undefined);
});

test('renders filters and toggles or deletes one', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<SmartFilterSettingsScreen />);

  expect(await screen.findByText('Recent')).toBeOnTheScreen();
  expect(screen.getByText('Q: lastread')).toBeOnTheScreen();
  expect(screen.getByText('Sort: release_at')).toBeOnTheScreen();

  await fireEvent.press(screen.getAllByRole('switch')[0]);
  await waitFor(() => expect(mockToggleFilter).toHaveBeenCalledWith(1));

  await fireEvent.press(screen.getAllByRole('button', {name: 'Delete'})[1]);
  const deleteCall = alertSpy.mock.calls.find(call => call[0] === 'Delete');
  expect(deleteCall?.[1]).toBe('Delete filter "Unread"?');
  const confirm = deleteCall?.[2]?.find(button => button.style === 'destructive');
  expect(confirm).toBeDefined();
  confirm?.onPress?.();
  await waitFor(() => expect(mockDeleteFilter).toHaveBeenCalledWith(2));
  alertSpy.mockRestore();
});

test('creates a smart filter with translations, query, and sort options', async () => {
  await renderWithProviders(<SmartFilterSettingsScreen />);
  await screen.findByText('Recent');

  await fireEvent.press(screen.getByRole('button', {name: 'Add'}));
  expect(await screen.findByText('Add')).toBeOnTheScreen();
  await fireEvent.changeText(screen.getByLabelText('Name'), 'Favorites');
  await fireEvent.changeText(screen.getByLabelText('Display name (CN)'), '收藏');
  await fireEvent.changeText(screen.getByLabelText('Display name (EN)'), 'Favorites');
  await fireEvent.changeText(screen.getByLabelText('Query'), 'favorite:true');
  await fireEvent.press(screen.getByRole('button', {name: 'release at'}));
  await fireEvent.changeText(screen.getByLabelText('Sort order'), '2');
  await fireEvent.changeText(screen.getByLabelText('Date from'), '2026-01-01');
  await fireEvent.changeText(screen.getByLabelText('Date to'), '2026-12-31');
  const modalSwitches = screen.getAllByRole('switch').slice(-3);
  expect(modalSwitches).toHaveLength(3);
  await fireEvent.press(modalSwitches[0]);
  await fireEvent.press(screen.getByRole('button', {name: 'Create'}));

  await waitFor(() =>
    expect(mockCreateFilter).toHaveBeenCalledWith(
      expect.objectContaining({
        name: 'Favorites',
        query: 'favorite:true',
        sort_by: 'release_at',
        sort_order: '2',
        date_from: '2026-01-01',
        date_to: '2026-12-31',
        newonly: true,
        enabled: true,
        translations: {zh: {text: '收藏'}, en: {text: 'Favorites'}},
      }),
    ),
  );
  await waitFor(() => expect(screen.queryByLabelText('Query')).toBeNull());
});

test('edits an existing smart filter', async () => {
  await renderWithProviders(<SmartFilterSettingsScreen />);
  await screen.findByText('Recent');

  await fireEvent.press(screen.getByText('Recent'));
  expect(await screen.findByText('Edit')).toBeOnTheScreen();
  await fireEvent.changeText(screen.getByLabelText('Query'), 'title');
  await fireEvent.press(screen.getByRole('button', {name: 'Save'}));

  await waitFor(() =>
    expect(mockUpdateFilter).toHaveBeenCalledWith(
      1,
      expect.objectContaining({name: 'Recent', query: 'title'}),
    ),
  );
  await waitFor(() => expect(screen.queryByLabelText('Query')).toBeNull());
});
