import React from 'react';
import {Alert} from 'react-native';
import {fireEvent, screen, waitFor} from '@testing-library/react-native';

import {ServerListScreen} from '../../src/screens/ServerListScreen';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockNavigate = jest.fn();
const mockReloadServers = jest.fn();
const mockSelectServer = jest.fn();
const mockDeleteServer = jest.fn();

let mockServers: Array<{
  id: string;
  name: string;
  baseUrl: string;
  lastUsedAt?: number;
}>;

jest.mock('@react-navigation/native', () => ({
  useFocusEffect: (callback: () => void | (() => void)) => {
    const ReactLib = require('react');
    ReactLib.useEffect(callback, [callback]);
  },
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({
    servers: mockServers,
    reloadServers: (...args: unknown[]) => mockReloadServers(...args),
    selectServer: (...args: unknown[]) => mockSelectServer(...args),
    deleteServer: (...args: unknown[]) => mockDeleteServer(...args),
  }),
}));

const navigation = {navigate: mockNavigate} as any;

function renderServerList() {
  return renderWithProviders(<ServerListScreen navigation={navigation} route={{} as any} />);
}

beforeEach(() => {
  jest.clearAllMocks();
  mockReloadServers.mockResolvedValue(undefined);
  mockSelectServer.mockResolvedValue(undefined);
  mockDeleteServer.mockResolvedValue(undefined);
  mockServers = [];
});

test('shows the empty state and opens the add server screen', async () => {
  await renderServerList();

  expect(await screen.findByText('No servers yet')).toBeOnTheScreen();
  expect(mockReloadServers).toHaveBeenCalledTimes(1);

  await fireEvent.press(screen.getByText('Add server'));

  expect(mockNavigate).toHaveBeenCalledWith('AddServer', {});
});

test('selects a server and opens it for editing', async () => {
  const server = {
    id: 'server-1',
    name: 'Home NAS',
    baseUrl: 'https://lanlu.test',
  };
  mockServers = [server];
  await renderServerList();

  await fireEvent.press(await screen.findByText('Home NAS'));
  expect(mockSelectServer).toHaveBeenCalledWith(server);

  await fireEvent.press(screen.getByRole('button', {name: 'Edit'}));
  expect(mockNavigate).toHaveBeenCalledWith('AddServer', {server});
});

test('asks for confirmation before deleting a server', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  mockServers = [{id: 'server-1', name: 'Home NAS', baseUrl: 'https://lanlu.test'}];
  await renderServerList();

  await fireEvent.press(await screen.findByRole('button', {name: 'Delete'}));

  expect(alertSpy).toHaveBeenCalledTimes(1);
  const [title, message, buttons] = alertSpy.mock.calls[0];
  expect(title).toBe('Delete server');
  expect(message).toBe('Remove Home NAS?');
  expect(mockDeleteServer).not.toHaveBeenCalled();

  const confirm = buttons?.find(button => button.style === 'destructive');
  expect(confirm).toBeDefined();
  confirm?.onPress?.();
  await waitFor(() =>
    expect(mockDeleteServer).toHaveBeenCalledWith('server-1'),
  );
  alertSpy.mockRestore();
});
