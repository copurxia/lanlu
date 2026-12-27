import React from 'react';
import {Alert} from 'react-native';
import {fireEvent, screen, waitFor} from '@testing-library/react-native';

import {UserSettingsScreen} from '../../src/screens/UserSettingsScreen';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGoBack = jest.fn();
const mockListUsers = jest.fn();
const mockCreateUser = jest.fn();
const mockToggleRole = jest.fn();
const mockDeleteUser = jest.fn();
const mockResetPassword = jest.fn();

jest.mock('@react-navigation/native', () => ({
  useNavigation: () => ({goBack: mockGoBack}),
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({
    user: {id: 'me', username: 'alice', isAdmin: true},
    isOffline: false,
  }),
}));

jest.mock('../../src/api/admin', () => ({
  adminListUsers: (...args: unknown[]) => mockListUsers(...args),
  adminCreateUser: (...args: unknown[]) => mockCreateUser(...args),
  adminToggleUserRole: (...args: unknown[]) => mockToggleRole(...args),
  adminDeleteUser: (...args: unknown[]) => mockDeleteUser(...args),
  adminResetUserPassword: (...args: unknown[]) => mockResetPassword(...args),
}));

const users = [
  {id: 'me', username: 'alice', isAdmin: true, createdAt: '2026-01-01T00:00:00Z'},
  {id: 'u2', username: 'bob', isAdmin: false, createdAt: '2026-02-01T00:00:00Z'},
];

beforeEach(() => {
  jest.clearAllMocks();
  mockListUsers.mockResolvedValue({data: {users}});
  mockCreateUser.mockResolvedValue({data: {generatedPassword: 'temp123'}});
  mockToggleRole.mockResolvedValue(undefined);
  mockDeleteUser.mockResolvedValue(undefined);
  mockResetPassword.mockResolvedValue(undefined);
});

test('toggles roles, deletes, and resets another user password', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<UserSettingsScreen />);

  expect(await screen.findByText('alice')).toBeOnTheScreen();
  expect(screen.getByText('bob')).toBeOnTheScreen();
  expect(screen.getByText('You')).toBeOnTheScreen();
  const switches = screen.getAllByRole('switch');
  expect(switches[0]).toBeDisabled();
  expect(switches[1]).toBeEnabled();

  await fireEvent.press(switches[1]);
  await waitFor(() => expect(mockToggleRole).toHaveBeenCalledWith('u2', true));

  await fireEvent.press(screen.getAllByRole('button', {name: 'Delete'})[1]);
  const deleteCall = alertSpy.mock.calls.find(call => call[0] === 'Confirm');
  expect(deleteCall?.[1]).toBe('Delete user "bob"?');
  const confirm = deleteCall?.[2]?.find(button => button.style === 'destructive');
  confirm?.onPress?.();
  await waitFor(() => expect(mockDeleteUser).toHaveBeenCalledWith('u2'));

  await fireEvent.press(
    screen.getAllByRole('button', {name: /^Reset/})[1],
  );
  expect(await screen.findByText('New password')).toBeOnTheScreen();
  await fireEvent.changeText(screen.getByLabelText('New password'), '123');
  await fireEvent.changeText(screen.getByLabelText('Confirm password'), '123');
  await fireEvent.press(screen.getByRole('button', {name: 'Confirm'}));
  expect(
    await screen.findByText('Password must be at least 6 characters'),
  ).toBeOnTheScreen();

  await fireEvent.changeText(screen.getByLabelText('New password'), 'secret1');
  await fireEvent.changeText(
    screen.getByLabelText('Confirm password'),
    'different',
  );
  await fireEvent.press(screen.getByRole('button', {name: 'Confirm'}));
  expect(await screen.findByText('Passwords do not match')).toBeOnTheScreen();

  await fireEvent.changeText(
    screen.getByLabelText('Confirm password'),
    'secret1',
  );
  await fireEvent.press(screen.getByRole('button', {name: 'Confirm'}));
  await waitFor(() =>
    expect(mockResetPassword).toHaveBeenCalledWith('u2', 'secret1'),
  );
  await waitFor(() =>
    expect(alertSpy).toHaveBeenCalledWith(
      'Success',
      'Password reset successfully',
    ),
  );
  alertSpy.mockRestore();
});

test('creates an admin user and shows the generated password', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<UserSettingsScreen />);
  await screen.findByText('alice');

  await fireEvent.press(screen.getByRole('button', {name: 'Add'}));
  expect(await screen.findByText('Create user')).toBeOnTheScreen();
  const createButton = screen.getByRole('button', {name: 'Create'});
  expect(createButton).toBeDisabled();

  await fireEvent.changeText(screen.getByLabelText('Username'), 'carol');
  expect(createButton).toBeEnabled();
  const switches = screen.getAllByRole('switch');
  await fireEvent.press(switches[switches.length - 1]);
  await fireEvent.press(createButton);

  await waitFor(() =>
    expect(mockCreateUser).toHaveBeenCalledWith({
      username: 'carol',
      isAdmin: true,
    }),
  );
  await waitFor(() =>
    expect(alertSpy).toHaveBeenCalledWith(
      'Success',
      'Created "carol", generated password: temp123',
    ),
  );
  alertSpy.mockRestore();
});
