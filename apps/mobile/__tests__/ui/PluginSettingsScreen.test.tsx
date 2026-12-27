import React from 'react';
import {Alert} from 'react-native';
import {fireEvent, screen, waitFor} from '@testing-library/react-native';

import {PluginSettingsScreen} from '../../src/screens/PluginSettingsScreen';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGoBack = jest.fn();
const mockListPlugins = jest.fn();
const mockTogglePlugin = jest.fn();
const mockDeletePlugin = jest.fn();
const mockInstallPlugin = jest.fn();
const mockUpdatePlugin = jest.fn();
const mockCheckPluginUpdate = jest.fn();
const mockGetPluginConfig = jest.fn();
const mockUpdatePluginConfig = jest.fn();

jest.mock('@react-navigation/native', () => ({
  useNavigation: () => ({goBack: mockGoBack}),
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({isOffline: false}),
}));

jest.mock('../../src/api/admin', () => ({
  adminListPlugins: (...args: unknown[]) => mockListPlugins(...args),
  adminTogglePlugin: (...args: unknown[]) => mockTogglePlugin(...args),
  adminDeletePlugin: (...args: unknown[]) => mockDeletePlugin(...args),
  adminInstallPlugin: (...args: unknown[]) => mockInstallPlugin(...args),
  adminUpdatePlugin: (...args: unknown[]) => mockUpdatePlugin(...args),
  adminCheckPluginUpdate: (...args: unknown[]) => mockCheckPluginUpdate(...args),
  adminGetPluginConfig: (...args: unknown[]) => mockGetPluginConfig(...args),
  adminUpdatePluginConfig: (...args: unknown[]) => mockUpdatePluginConfig(...args),
}));

const plugins = [
  {
    id: 1,
    namespace: 'meta',
    name: 'Meta Fetcher',
    version: '1.0.0',
    plugin_type: 'metadata',
    enabled: true,
    description: 'Fetches metadata',
    author: 'Alice',
    update_url: 'https://example.com/meta.json',
  },
  {
    id: 2,
    namespace: 'down',
    name: 'Downloader',
    version: '2.0.0',
    plugin_type: 'download',
    enabled: false,
  },
];

beforeEach(() => {
  jest.clearAllMocks();
  mockListPlugins.mockResolvedValue({data: {plugins}});
  mockTogglePlugin.mockResolvedValue(undefined);
  mockDeletePlugin.mockResolvedValue(undefined);
  mockInstallPlugin.mockResolvedValue(undefined);
  mockUpdatePlugin.mockResolvedValue(undefined);
  mockCheckPluginUpdate.mockResolvedValue({data: {has_update: true}});
  mockGetPluginConfig.mockResolvedValue({data: {has_schema: false}});
  mockUpdatePluginConfig.mockResolvedValue(undefined);
});

test('filters plugins and runs toggle, update check, update, and delete actions', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<PluginSettingsScreen />);

  expect(await screen.findByText('Meta Fetcher')).toBeOnTheScreen();
  expect(screen.getByText('Downloader')).toBeOnTheScreen();

  await fireEvent.press(screen.getByRole('button', {name: 'Download'}));
  expect(screen.queryByText('Meta Fetcher')).not.toBeOnTheScreen();
  await fireEvent.press(screen.getByRole('button', {name: 'All'}));
  expect(screen.getByText('Meta Fetcher')).toBeOnTheScreen();

  await fireEvent.press(screen.getAllByRole('switch')[0]);
  await waitFor(() => expect(mockTogglePlugin).toHaveBeenCalledWith('meta', false));

  await fireEvent.press(
    screen.getAllByRole('button', {name: 'Check Update'})[0],
  );
  await waitFor(() => expect(mockCheckPluginUpdate).toHaveBeenCalledWith('meta'));

  await fireEvent.press(screen.getAllByRole('button', {name: 'Update'})[0]);
  await waitFor(() => expect(mockUpdatePlugin).toHaveBeenCalledWith('meta', false));

  await fireEvent.press(screen.getAllByRole('button', {name: 'Delete'})[0]);
  const deleteCall = alertSpy.mock.calls.find(call => call[0] === 'Confirm');
  expect(deleteCall).toBeDefined();
  const confirm = deleteCall?.[2]?.find(button => button.style === 'destructive');
  confirm?.onPress?.();
  await waitFor(() => expect(mockDeletePlugin).toHaveBeenCalledWith('meta'));

  mockCheckPluginUpdate.mockClear();
  await fireEvent.press(screen.getByRole('button', {name: 'Check All'}));
  await waitFor(() => expect(mockCheckPluginUpdate).toHaveBeenCalledWith('meta'));
  expect(alertSpy).toHaveBeenCalledWith(
    'Success',
    '1 updates, 0 latest, 0 failed',
  );
  alertSpy.mockRestore();
});

test('installs a plugin from a URL', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<PluginSettingsScreen />);
  await screen.findByText('Meta Fetcher');

  await fireEvent.press(screen.getByRole('button', {name: 'Install'}));
  expect(await screen.findByLabelText('Install URL')).toBeOnTheScreen();
  await fireEvent.changeText(
    screen.getByLabelText('Install URL'),
    '  https://example.com/plugin.lanlu  ',
  );
  const installButtons = screen.getAllByRole('button', {name: 'Install'});
  await fireEvent.press(installButtons[installButtons.length - 1]);

  await waitFor(() =>
    expect(mockInstallPlugin).toHaveBeenCalledWith(
      'https://example.com/plugin.lanlu',
    ),
  );
  await waitFor(() =>
    expect(alertSpy).toHaveBeenCalledWith(
      'Success',
      'Plugin installed successfully',
    ),
  );
  alertSpy.mockRestore();
});

test('loads and saves plugin configuration parameters', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  mockGetPluginConfig.mockResolvedValueOnce({
    data: {
      has_schema: true,
      parameters: [
        {type: 'bool', desc: 'Enable cache', default_value: false},
        {type: 'string', desc: 'API key', value: 'abc'},
      ],
    },
  });
  await renderWithProviders(<PluginSettingsScreen />);
  await screen.findByText('Meta Fetcher');

  await fireEvent.press(
    screen.getAllByRole('button', {name: 'Configure'})[0],
  );
  expect(await screen.findByText('Enable cache')).toBeOnTheScreen();
  expect(screen.getByDisplayValue('abc')).toBeOnTheScreen();

  await fireEvent.press(screen.getAllByRole('switch').slice(-1)[0]);
  await fireEvent.changeText(screen.getByDisplayValue('abc'), 'xyz');
  await fireEvent.press(screen.getByRole('button', {name: 'Save'}));

  await waitFor(() =>
    expect(mockUpdatePluginConfig).toHaveBeenCalledWith('meta', [
      {type: 'bool', desc: 'Enable cache', default_value: false, value: true},
      {type: 'string', desc: 'API key', value: 'xyz'},
    ]),
  );
  await waitFor(() =>
    expect(alertSpy).toHaveBeenCalledWith('Success', 'Configuration saved'),
  );
  alertSpy.mockRestore();
});
