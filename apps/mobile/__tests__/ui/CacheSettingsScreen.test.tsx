import React from 'react';
import {Alert} from 'react-native';
import {act, fireEvent, screen} from '@testing-library/react-native';
import FastImage from '@d11/react-native-fast-image';

import {CacheSettingsScreen} from '../../src/screens/CacheSettingsScreen';
import {useOfflineArchiveStore} from '../../src/stores/offlineArchiveStore';
import {useOfflineFeedStore} from '../../src/stores/offlineFeedStore';
import {useOfflineGeneralStore} from '../../src/stores/offlineGeneralStore';
import {useOfflineSettingsStore} from '../../src/stores/offlineSettingsStore';
import {useOfflineTankoubonStore} from '../../src/stores/offlineTankoubonStore';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGoBack = jest.fn();
const clearDiskCache = FastImage.clearDiskCache as jest.Mock;
const clearMemoryCache = FastImage.clearMemoryCache as jest.Mock;

jest.mock('@react-navigation/native', () => ({
  useNavigation: () => ({goBack: mockGoBack}),
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({isOffline: false}),
}));

beforeEach(() => {
  jest.clearAllMocks();
  useOfflineArchiveStore.setState({archives: {}});
  useOfflineFeedStore.setState({feedCache: {}});
  useOfflineTankoubonStore.setState({tankoubons: {}});
  useOfflineGeneralStore.setState({favorites: {}});
  useOfflineSettingsStore.setState({dashboard: {}});
});

test('disables system cache clearing when there is no cached data', async () => {
  await renderWithProviders(<CacheSettingsScreen />);

  expect(screen.getByText('0 items cached')).toBeOnTheScreen();
  expect(
    screen.getByRole('button', {name: 'Clear system cache'}),
  ).toBeDisabled();
  expect(
    screen.getByRole('button', {name: 'Clear image cache'}),
  ).toBeEnabled();
});

test('confirms and clears all cached data and images', async () => {
  useOfflineArchiveStore.setState({archives: {a1: {}} as any});
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<CacheSettingsScreen />);

  expect(screen.getByText('1 items cached')).toBeOnTheScreen();
  const clearButton = screen.getByRole('button', {name: 'Clear system cache'});
  expect(clearButton).toBeEnabled();

  await fireEvent.press(clearButton);
  expect(alertSpy).toHaveBeenCalledTimes(1);
  const [title, message, buttons] = alertSpy.mock.calls[0];
  expect(title).toBe('Clear all cache');
  expect(message).toBe(
    'Clear all locally cached data and images? Cached images will be re-downloaded on next load.',
  );
  expect(clearDiskCache).not.toHaveBeenCalled();

  const confirm = buttons?.find(button => button.style === 'destructive');
  expect(confirm).toBeDefined();
  await act(async () => {
    await confirm?.onPress?.();
  });

  expect(clearDiskCache).toHaveBeenCalledTimes(1);
  expect(clearMemoryCache).toHaveBeenCalledTimes(1);
  expect(useOfflineArchiveStore.getState().archives).toEqual({});
  expect(alertSpy).toHaveBeenLastCalledWith('Success', 'Cache cleared');
  alertSpy.mockRestore();
});

test('confirms and clears only the image cache', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<CacheSettingsScreen />);

  await fireEvent.press(
    screen.getByRole('button', {name: 'Clear image cache'}),
  );
  const [title, message, buttons] = alertSpy.mock.calls[0];
  expect(title).toBe('Clear image cache');
  expect(message).toBe(
    'Clear all cached images? Images will be re-downloaded on next load.',
  );

  const confirm = buttons?.find(button => button.style === 'destructive');
  expect(confirm).toBeDefined();
  await act(async () => {
    await confirm?.onPress?.();
  });

  expect(clearDiskCache).toHaveBeenCalledTimes(1);
  expect(clearMemoryCache).toHaveBeenCalledTimes(1);
  expect(alertSpy).toHaveBeenLastCalledWith('Success', 'Image cache cleared');
  alertSpy.mockRestore();
});
