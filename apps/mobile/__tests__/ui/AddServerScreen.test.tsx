import React from 'react';
import {fireEvent, screen, waitFor} from '@testing-library/react-native';

import {AddServerScreen} from '../../src/screens/AddServerScreen';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockTestServer = jest.fn();
const mockSaveServer = jest.fn();
const mockSelectServer = jest.fn();

jest.mock('../../src/api/lanlu', () => ({
  testServer: (...args: unknown[]) => mockTestServer(...args),
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({
    saveServer: (...args: unknown[]) => mockSaveServer(...args),
    selectServer: (...args: unknown[]) => mockSelectServer(...args),
  }),
}));

const navigation = {popToTop: jest.fn()} as any;

function renderAddServer() {
  return renderWithProviders(
    <AddServerScreen navigation={navigation} route={{params: {}} as any} />,
  );
}

beforeEach(() => {
  jest.clearAllMocks();
});

test('requires a server URL before testing or saving', async () => {
  await renderAddServer();

  await fireEvent.press(screen.getByRole('button', {name: 'Test'}));
  expect(screen.getByText('Server URL is required.')).toBeOnTheScreen();
  expect(mockTestServer).not.toHaveBeenCalled();

  await fireEvent.press(screen.getByRole('button', {name: 'Save'}));
  expect(mockSaveServer).not.toHaveBeenCalled();
});

test('rejects unsupported URL schemes before calling the server', async () => {
  await renderAddServer();

  await fireEvent.changeText(
    screen.getByLabelText('Server URL'),
    'ftp://lanlu.test',
  );
  await fireEvent.press(screen.getByRole('button', {name: 'Test'}));

  expect(
    screen.getByText('Server URL must start with http:// or https://.'),
  ).toBeOnTheScreen();
  expect(mockTestServer).not.toHaveBeenCalled();
});

test('tests a normalized server URL and reports success or failure', async () => {
  mockTestServer.mockResolvedValueOnce(undefined);
  await renderAddServer();

  await fireEvent.changeText(
    screen.getByLabelText('Server URL'),
    '  https://lanlu.test/  ',
  );
  await fireEvent.press(screen.getByRole('button', {name: 'Test'}));

  expect(mockTestServer).toHaveBeenCalledWith('https://lanlu.test');
  expect(await screen.findByText('Connection succeeded.')).toBeOnTheScreen();

  mockTestServer.mockRejectedValueOnce(new Error('Connection timed out'));
  await fireEvent.press(screen.getByRole('button', {name: 'Test'}));

  expect(await screen.findByText('Connection timed out')).toBeOnTheScreen();
});

test('saves the server, selects it, and returns to the server list', async () => {
  const savedServer = {
    id: 'server-2',
    name: 'Home',
    baseUrl: 'https://lanlu.test',
  };
  mockSaveServer.mockResolvedValueOnce(savedServer);
  mockSelectServer.mockResolvedValueOnce(undefined);
  await renderAddServer();

  await fireEvent.changeText(screen.getByLabelText('Name'), 'Home');
  await fireEvent.changeText(
    screen.getByLabelText('Server URL'),
    'https://lanlu.test/',
  );
  await fireEvent.press(screen.getByRole('button', {name: 'Save'}));

  await waitFor(() => expect(navigation.popToTop).toHaveBeenCalledTimes(1));
  expect(mockSaveServer).toHaveBeenCalledWith({
    id: undefined,
    name: 'Home',
    baseUrl: 'https://lanlu.test',
  });
  expect(mockSelectServer).toHaveBeenCalledWith(savedServer);
});

test('keeps the form open and shows a save error', async () => {
  mockSaveServer.mockRejectedValueOnce(new Error('Failed to persist server'));
  await renderAddServer();

  await fireEvent.changeText(screen.getByLabelText('Server URL'), 'http://nas');
  await fireEvent.press(screen.getByRole('button', {name: 'Save'}));

  expect(
    await screen.findByText('Failed to persist server'),
  ).toBeOnTheScreen();
  expect(navigation.popToTop).not.toHaveBeenCalled();
});
