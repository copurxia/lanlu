import React from 'react';
import {Alert} from 'react-native';
import {fireEvent, screen, waitFor} from '@testing-library/react-native';

import {SystemSettingsScreen} from '../../src/screens/SystemSettingsScreen';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGoBack = jest.fn();
const mockListSettings = jest.fn();
const mockUpdateSettings = jest.fn();

jest.mock('@react-navigation/native', () => ({
  useNavigation: () => ({goBack: mockGoBack}),
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({isOffline: false}),
}));

jest.mock('../../src/api/admin', () => ({
  adminListSystemSettings: (...args: unknown[]) => mockListSettings(...args),
  adminUpdateSystemSettings: (...args: unknown[]) => mockUpdateSettings(...args),
}));

const systemSettings = [
  {
    key: 'storage.path',
    value: '/data',
    valueType: 'string',
    category: 'storage',
    description: 'Storage path',
  },
  {
    key: 'storage.max',
    value: '10',
    valueType: 'integer',
    category: 'storage',
    description: {en: 'Max items', zh: '最大数量'},
  },
  {
    key: 'performance.enabled',
    value: 'true',
    valueType: 'boolean',
    category: 'performance',
    description: 'Enable performance mode',
  },
  {
    key: 'AI_ENABLED',
    value: 'true',
    valueType: 'boolean',
    category: 'ai',
    description: {en: 'Enable AI', zh: '启用 AI'},
  },
  {
    key: 'AI_API_KEY',
    value: 'sk-test',
    valueType: 'string',
    category: 'ai',
    description: 'API key',
  },
  {
    key: 'AI_SYSTEM_PROMPT',
    value: 'You are a helper',
    valueType: 'text',
    category: 'ai',
    description: JSON.stringify({en: 'System prompt', zh: '系统提示'}),
  },
];

beforeEach(() => {
  jest.clearAllMocks();
  mockListSettings.mockResolvedValue({data: {settings: systemSettings}});
  mockUpdateSettings.mockResolvedValue({});
});

test('loads settings, switches categories, and saves edited values', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<SystemSettingsScreen />);

  expect(await screen.findByText('Storage path')).toBeOnTheScreen();
  expect(screen.getByText('Max items')).toBeOnTheScreen();
  const input = screen.getByDisplayValue('/data');
  const saveButton = screen.getByRole('button', {name: 'Save'});
  expect(saveButton).toBeDisabled();

  await fireEvent.changeText(input, '/new-data');
  expect(saveButton).toBeEnabled();
  await fireEvent.press(saveButton);

  await waitFor(() =>
    expect(mockUpdateSettings).toHaveBeenCalledWith({'storage.path': '/new-data'}),
  );
  await waitFor(() =>
    expect(alertSpy).toHaveBeenCalledWith('', 'Settings saved'),
  );
  alertSpy.mockRestore();
});

test('toggles boolean settings on another category tab', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<SystemSettingsScreen />);
  await screen.findByText('Storage path');

  await fireEvent.press(screen.getByRole('button', {name: /Performance/}));
  const settingSwitch = await screen.findByRole('switch');
  expect(settingSwitch).toBeChecked();
  expect(screen.getByRole('button', {name: 'Save'})).toBeDisabled();

  await fireEvent.press(settingSwitch);

  expect(screen.getByRole('switch')).not.toBeChecked();
  const saveButton = screen.getByRole('button', {name: 'Save'});
  expect(saveButton).toBeEnabled();
  await fireEvent.press(saveButton);

  await waitFor(() =>
    expect(mockUpdateSettings).toHaveBeenCalledWith({
      'performance.enabled': 'false',
    }),
  );
  await waitFor(() =>
    expect(alertSpy).toHaveBeenCalledWith('', 'Settings saved'),
  );
  alertSpy.mockRestore();
});

test('shows AI settings notice, JSON descriptions and multiline text', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<SystemSettingsScreen />);
  await screen.findByText('Storage path');

  await fireEvent.press(screen.getByRole('button', {name: /AI Assistant/}));
  expect(
    await screen.findByText(/AI assistant settings: once enabled/),
  ).toBeOnTheScreen();
  expect(screen.getByText('Enable AI')).toBeOnTheScreen();
  expect(screen.getByText('System prompt')).toBeOnTheScreen();

  const promptInput = screen.getByDisplayValue('You are a helper');
  await fireEvent.changeText(promptInput, 'You are a better helper');
  const saveButton = screen.getByRole('button', {name: 'Save'});
  expect(saveButton).toBeEnabled();
  await fireEvent.press(saveButton);

  await waitFor(() =>
    expect(mockUpdateSettings).toHaveBeenCalledWith({
      AI_SYSTEM_PROMPT: 'You are a better helper',
    }),
  );
  await waitFor(() =>
    expect(alertSpy).toHaveBeenCalledWith('', 'Settings saved'),
  );
  alertSpy.mockRestore();
});
