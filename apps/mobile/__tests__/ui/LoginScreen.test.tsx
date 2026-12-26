import React from 'react';
import {fireEvent, screen} from '@testing-library/react-native';

import {LoginScreen} from '../../src/screens/LoginScreen';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockSignIn = jest.fn();
const mockVerifyTotp = jest.fn();
const mockDismissTotp = jest.fn();
const mockShowServerList = jest.fn();

let mockAuth: {
  activeServer: {id: string; name: string; baseUrl: string};
  signIn: jest.Mock;
  totpChallenge: {challengeId: string} | null;
  verifyTotp: jest.Mock;
  dismissTotp: jest.Mock;
  showServerList: jest.Mock;
};

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => mockAuth,
}));

beforeEach(() => {
  jest.clearAllMocks();
  mockShowServerList.mockResolvedValue(undefined);
  mockAuth = {
    activeServer: {id: 'server-1', name: 'Home NAS', baseUrl: 'https://lanlu.test'},
    signIn: mockSignIn,
    totpChallenge: null,
    verifyTotp: mockVerifyTotp,
    dismissTotp: mockDismissTotp,
    showServerList: mockShowServerList,
  };
});

test('shows validation error when submitting empty credentials', async () => {
  await renderWithProviders(<LoginScreen />);

  expect(screen.getByText('Home NAS')).toBeOnTheScreen();
  expect(screen.getByText('https://lanlu.test')).toBeOnTheScreen();

  await fireEvent.press(screen.getByRole('button', {name: 'Sign in'}));

  expect(
    screen.getByText('Username and password are required.'),
  ).toBeOnTheScreen();
  expect(mockSignIn).not.toHaveBeenCalled();
});

test('submits credentials and shows the login error returned by the server', async () => {
  mockSignIn.mockRejectedValueOnce(new Error('Invalid credentials'));
  await renderWithProviders(<LoginScreen />);

  await fireEvent.changeText(screen.getByLabelText('Username'), 'alice');
  await fireEvent.changeText(screen.getByLabelText('Password'), 'wrong-secret');
  await fireEvent.press(screen.getByRole('button', {name: 'Sign in'}));

  expect(mockSignIn).toHaveBeenCalledWith({
    username: 'alice',
    password: 'wrong-secret',
  });
  expect(await screen.findByText('Invalid credentials')).toBeOnTheScreen();
});

test('shows TOTP inputs and verifies a code when challenged', async () => {
  mockAuth.totpChallenge = {challengeId: 'challenge-1'};
  mockVerifyTotp.mockResolvedValueOnce(undefined);
  await renderWithProviders(<LoginScreen />);

  expect(screen.queryByLabelText('Password')).not.toBeOnTheScreen();
  expect(screen.getByLabelText('TOTP Code')).toBeOnTheScreen();
  expect(screen.getByLabelText('Recovery Code')).toBeOnTheScreen();

  await fireEvent.press(screen.getByRole('button', {name: 'Verify'}));
  expect(
    screen.getByText('Enter a TOTP code or recovery code'),
  ).toBeOnTheScreen();
  expect(mockVerifyTotp).not.toHaveBeenCalled();

  await fireEvent.changeText(screen.getByLabelText('TOTP Code'), '123456');
  await fireEvent.press(screen.getByRole('button', {name: 'Verify'}));

  expect(mockVerifyTotp).toHaveBeenCalledWith({
    code: '123456',
    recoveryCode: '',
  });

  await fireEvent.press(screen.getByText('← Back to password login'));
  expect(mockDismissTotp).toHaveBeenCalledTimes(1);
});

test('switches server from the login screen', async () => {
  await renderWithProviders(<LoginScreen />);

  await fireEvent.press(screen.getByRole('button', {name: 'Switch server'}));

  expect(mockShowServerList).toHaveBeenCalledTimes(1);
});
