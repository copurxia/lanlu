import React from 'react';
import {fireEvent, screen} from '@testing-library/react-native';

import {getStoredStringSync} from '../../src/storage/mmkv';
import {ThemeSettingsScreen} from '../../src/screens/ThemeSettingsScreen';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGoBack = jest.fn();

jest.mock('@react-navigation/native', () => ({
  useNavigation: () => ({goBack: mockGoBack}),
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({isOffline: false}),
}));

beforeEach(() => {
  jest.clearAllMocks();
});

test('selects the dark theme and persists it', async () => {
  await renderWithProviders(<ThemeSettingsScreen />);

  expect(screen.getByText('Theme')).toBeOnTheScreen();
  expect(screen.getByLabelText('Light')).toBeSelected();

  await fireEvent.press(screen.getByLabelText('Dark'));

  expect(screen.getByLabelText('Dark')).toBeSelected();
  expect(screen.getByLabelText('Light')).not.toBeSelected();
  expect(getStoredStringSync('app-theme')).toBe('dark');
});

test('can return to following the system theme', async () => {
  await renderWithProviders(<ThemeSettingsScreen />);

  await fireEvent.press(screen.getByLabelText('Dark'));
  await fireEvent.press(screen.getByLabelText('Follow system'));

  expect(screen.getByLabelText('Follow system')).toBeSelected();
  expect(screen.getByLabelText('Dark')).not.toBeSelected();
  expect(getStoredStringSync('app-theme')).toBe('system');
});
