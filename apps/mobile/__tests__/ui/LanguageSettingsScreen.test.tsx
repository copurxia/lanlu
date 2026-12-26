import React from 'react';
import {fireEvent, screen} from '@testing-library/react-native';

import {getStoredStringSync} from '../../src/storage/mmkv';
import {LanguageSettingsScreen} from '../../src/screens/LanguageSettingsScreen';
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

test('switches the app language and persists the preference', async () => {
  await renderWithProviders(<LanguageSettingsScreen />);

  expect(screen.getByText('Language')).toBeOnTheScreen();
  expect(screen.getByLabelText('English')).toBeSelected();

  await fireEvent.press(screen.getByLabelText('简体中文'));

  expect(screen.getByText('语言')).toBeOnTheScreen();
  expect(screen.getByLabelText('简体中文')).toBeSelected();
  expect(screen.getByLabelText('English')).not.toBeSelected();
  expect(getStoredStringSync('app-language')).toBe('zh');
});

test('can switch the language back to English', async () => {
  await renderWithProviders(<LanguageSettingsScreen />);

  await fireEvent.press(screen.getByLabelText('简体中文'));
  await fireEvent.press(screen.getByLabelText('English'));

  expect(screen.getByText('Language')).toBeOnTheScreen();
  expect(screen.getByLabelText('English')).toBeSelected();
  expect(getStoredStringSync('app-language')).toBe('en');
});
