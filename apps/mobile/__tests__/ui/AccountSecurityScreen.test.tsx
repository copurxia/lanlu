import React from 'react';
import {Alert, Share} from 'react-native';
import {act, fireEvent, screen, waitFor} from '@testing-library/react-native';

import {AccountSecurityScreen} from '../../src/screens/AccountSecurityScreen';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGoBack = jest.fn();
const mockSignOut = jest.fn();
const mockRefreshMe = jest.fn();
const mockApiClient = {
  get: jest.fn(),
  post: jest.fn(),
  put: jest.fn(),
};
const mockShareLocalTextFile = jest.fn();
const mockPasskeyRegister = jest.fn();
const mockPasskeyAuthenticate = jest.fn();
let mockPasskeySupported = true;

const mockApi = {
  getStepUpOptions: jest.fn(),
  verifyStepUpPassword: jest.fn(),
  verifyStepUpTotp: jest.fn(),
  getWebauthnStepUpOptions: jest.fn(),
  verifyWebauthnStepUp: jest.fn(),
  getTotpStatus: jest.fn(),
  listPasskeyCredentials: jest.fn(),
  listSessions: jest.fn(),
  listTokens: jest.fn(),
  changeUsername: jest.fn(),
  changePassword: jest.fn(),
  startTotpEnrollment: jest.fn(),
  confirmTotpEnrollment: jest.fn(),
  regenerateRecoveryCodes: jest.fn(),
  disableTotp: jest.fn(),
  getWebauthnRegisterOptions: jest.fn(),
  verifyWebauthnRegistration: jest.fn(),
  revokePasskeyCredential: jest.fn(),
  revokeSession: jest.fn(),
  revokeOtherSessions: jest.fn(),
  createToken: jest.fn(),
  getTokenPermissions: jest.fn(),
  updateTokenPermissions: jest.fn(),
  revokeToken: jest.fn(),
};

jest.mock('@react-navigation/native', () => ({
  useNavigation: () => ({goBack: mockGoBack}),
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({
    user: {id: 7, username: 'alice', isAdmin: true, avatarAssetId: null},
    status: 'authenticated',
    signOut: (...args: unknown[]) => mockSignOut(...args),
    refreshMe: (...args: unknown[]) => mockRefreshMe(...args),
    isOffline: false,
  }),
}));

jest.mock('../../src/native/PasskeyModule', () => ({
  PasskeyModule: {
    isSupported: () => mockPasskeySupported,
    register: (...args: unknown[]) => mockPasskeyRegister(...args),
    authenticate: (...args: unknown[]) => mockPasskeyAuthenticate(...args),
  },
}));

jest.mock('../../src/native/LanluMediaProxy', () => ({
  shareLocalTextFile: (...args: unknown[]) => mockShareLocalTextFile(...args),
}));

jest.mock('../../src/api/client', () => {
  const actual = jest.requireActual('../../src/api/client');
  return {
    ...actual,
    buildAuthorizedAssetImageSource: jest.fn(() => Promise.resolve(undefined)),
    apiClient: {
      get: (...args: unknown[]) => mockApiClient.get(...args),
      post: (...args: unknown[]) => mockApiClient.post(...args),
      put: (...args: unknown[]) => mockApiClient.put(...args),
    },
  };
});

jest.mock('../../src/api/lanlu', () => {
  const actual = jest.requireActual('../../src/api/lanlu');
  return {
    ...actual,
    getStepUpOptions: (...args: unknown[]) => mockApi.getStepUpOptions(...args),
    verifyStepUpPassword: (...args: unknown[]) => mockApi.verifyStepUpPassword(...args),
    verifyStepUpTotp: (...args: unknown[]) => mockApi.verifyStepUpTotp(...args),
    getWebauthnStepUpOptions: (...args: unknown[]) => mockApi.getWebauthnStepUpOptions(...args),
    verifyWebauthnStepUp: (...args: unknown[]) => mockApi.verifyWebauthnStepUp(...args),
    getTotpStatus: (...args: unknown[]) => mockApi.getTotpStatus(...args),
    listPasskeyCredentials: (...args: unknown[]) => mockApi.listPasskeyCredentials(...args),
    listSessions: (...args: unknown[]) => mockApi.listSessions(...args),
    listTokens: (...args: unknown[]) => mockApi.listTokens(...args),
    changeUsername: (...args: unknown[]) => mockApi.changeUsername(...args),
    changePassword: (...args: unknown[]) => mockApi.changePassword(...args),
    startTotpEnrollment: (...args: unknown[]) => mockApi.startTotpEnrollment(...args),
    confirmTotpEnrollment: (...args: unknown[]) => mockApi.confirmTotpEnrollment(...args),
    regenerateRecoveryCodes: (...args: unknown[]) => mockApi.regenerateRecoveryCodes(...args),
    disableTotp: (...args: unknown[]) => mockApi.disableTotp(...args),
    getWebauthnRegisterOptions: (...args: unknown[]) => mockApi.getWebauthnRegisterOptions(...args),
    verifyWebauthnRegistration: (...args: unknown[]) => mockApi.verifyWebauthnRegistration(...args),
    revokePasskeyCredential: (...args: unknown[]) => mockApi.revokePasskeyCredential(...args),
    revokeSession: (...args: unknown[]) => mockApi.revokeSession(...args),
    revokeOtherSessions: (...args: unknown[]) => mockApi.revokeOtherSessions(...args),
    createToken: (...args: unknown[]) => mockApi.createToken(...args),
    getTokenPermissions: (...args: unknown[]) => mockApi.getTokenPermissions(...args),
    updateTokenPermissions: (...args: unknown[]) => mockApi.updateTokenPermissions(...args),
    revokeToken: (...args: unknown[]) => mockApi.revokeToken(...args),
  };
});

const {launchImageLibrary} = require('react-native-image-picker');

let totpStatus = {enabled: false, recoveryCodesRemaining: 0};

beforeEach(() => {
  jest.clearAllMocks();
  mockPasskeySupported = true;
  totpStatus = {enabled: false, recoveryCodesRemaining: 0};
  mockSignOut.mockResolvedValue(undefined);
  mockRefreshMe.mockResolvedValue(undefined);
  mockShareLocalTextFile.mockResolvedValue('file:///shared.txt');
  mockApiClient.get.mockReset();
  mockApiClient.post.mockResolvedValue({data: {data: {taskId: '42'}}});
  mockApiClient.put.mockResolvedValue({});
  mockApi.getStepUpOptions.mockResolvedValue({data: {methods: ['totp']}});
  mockApi.verifyStepUpTotp.mockResolvedValue({});
  mockApi.verifyStepUpPassword.mockResolvedValue({});
  mockApi.getTotpStatus.mockImplementation(async () => ({data: totpStatus}));
  mockApi.listPasskeyCredentials.mockResolvedValue({
    data: {
      credentials: [
        {id: 11, name: 'iPhone', algorithm: 'ES256', userVerified: true},
      ],
    },
  });
  mockApi.listSessions.mockResolvedValue({
    data: {
      sessions: [
        {id: 1, name: 'Phone', prefix: 'abc', current: true},
        {id: 2, name: 'Laptop', prefix: 'def', current: false},
      ],
    },
  });
  mockApi.listTokens.mockResolvedValue({
    data: {tokens: [{id: 5, name: 'CI', prefix: 'tok'}]},
  });
  mockApi.changeUsername.mockResolvedValue({});
  mockApi.startTotpEnrollment.mockResolvedValue({
    data: {
      challengeId: 'challenge-1',
      otpauthUri: 'otpauth://totp/Lanlu?secret=JBSWY3DPEHPK3PXP',
      manualEntryKey: 'JBSWY3DPEHPK3PXP',
    },
  });
  mockApi.confirmTotpEnrollment.mockResolvedValue({
    data: {recoveryCodes: ['AAAA-1111', 'BBBB-2222']},
  });
  mockApi.regenerateRecoveryCodes.mockResolvedValue({
    data: {recoveryCodes: ['CCCC-3333']},
  });
  mockApi.disableTotp.mockResolvedValue({});
  mockApi.getWebauthnRegisterOptions.mockResolvedValue({
    data: {challengeId: 'ch-reg', publicKey: {challenge: 'abc'}},
  });
  mockPasskeyRegister.mockResolvedValue({id: 'cred-1'});
  mockApi.verifyWebauthnRegistration.mockResolvedValue({});
  mockApi.revokePasskeyCredential.mockResolvedValue({});
  mockApi.revokeSession.mockResolvedValue({});
  mockApi.revokeOtherSessions.mockResolvedValue({});
  mockApi.createToken.mockResolvedValue({
    data: {token: {token: 'lanlu_tok_secret'}},
  });
  mockApi.getTokenPermissions.mockResolvedValue({
    data: {
      permissions: [
        {
          key: 'read',
          label: '读取数据',
          label_en: 'Read data',
          description: '读取数据',
          description_en: 'Read data',
        },
        {
          key: 'write',
          label: '写入数据',
          label_en: 'Write data',
          description: '写入数据',
          description_en: 'Write data',
        },
      ],
    },
  });
  mockApi.updateTokenPermissions.mockResolvedValue({});
  mockApi.revokeToken.mockResolvedValue({});
  launchImageLibrary.mockResolvedValue({assets: []});
});

async function completeStepUp() {
  expect(await screen.findByText('Verification required')).toBeOnTheScreen();
  const inputs = screen.getAllByPlaceholderText('Enter 6-digit code');
  await fireEvent.changeText(inputs[inputs.length - 1], '123456');
  await fireEvent.press(screen.getByText('Verify'));
  await waitFor(() => expect(mockApi.verifyStepUpTotp).toHaveBeenCalled());
  await waitFor(() =>
    expect(screen.queryByText('Verification required')).toBeNull(),
  );
}

test('loads security data, updates username and signs out', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<AccountSecurityScreen />);

  expect(await screen.findByText('Account Security')).toBeOnTheScreen();
  expect(screen.getByText('alice')).toBeOnTheScreen();
  expect(await screen.findByText('iPhone')).toBeOnTheScreen();
  expect(screen.getByText('Phone')).toBeOnTheScreen();
  expect(screen.getByText('CI')).toBeOnTheScreen();

  await fireEvent.changeText(screen.getByLabelText('Username'), 'alice2');
  await fireEvent.press(screen.getByText('Save'));
  await waitFor(() => expect(mockApi.changeUsername).toHaveBeenCalledWith('alice2'));
  expect(alertSpy).toHaveBeenCalledWith('', 'Credentials updated successfully.');

  alertSpy.mockClear();
  await fireEvent.press(screen.getByText('Log out'));
  expect(alertSpy).toHaveBeenCalledWith(
    'Sign out',
    'Clear the session for this server?',
    expect.any(Array),
  );
  const buttons = alertSpy.mock.calls[0][2] as Array<{
    style?: string;
    onPress?: () => Promise<void> | void;
  }>;
  await act(async () => {
    await buttons.find(button => button.style === 'destructive')?.onPress?.();
  });
  expect(mockSignOut).toHaveBeenCalled();
  alertSpy.mockRestore();
});

test('handles unsupported passkeys and refreshes lists', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  mockPasskeySupported = false;
  await renderWithProviders(<AccountSecurityScreen />);

  await waitFor(() =>
    expect(alertSpy).toHaveBeenCalledWith(
      'Passkeys',
      'Passkeys are not supported on this device.',
    ),
  );
  expect(mockApi.listPasskeyCredentials).not.toHaveBeenCalled();
  expect(
    screen.getAllByText('Passkeys are not supported on this device.').length,
  ).toBeGreaterThan(0);

  mockPasskeySupported = true;
  alertSpy.mockRestore();
});

test('refreshes TOTP, passkeys, sessions and tokens', async () => {
  await renderWithProviders(<AccountSecurityScreen />);
  await screen.findByText('iPhone');

  const initial = {
    totp: mockApi.getTotpStatus.mock.calls.length,
    passkeys: mockApi.listPasskeyCredentials.mock.calls.length,
    sessions: mockApi.listSessions.mock.calls.length,
    tokens: mockApi.listTokens.mock.calls.length,
  };
  const refreshButtons = screen.getAllByRole('button', {name: 'Refresh'});
  expect(refreshButtons).toHaveLength(4);
  await fireEvent.press(refreshButtons[0]);
  await fireEvent.press(refreshButtons[1]);
  await fireEvent.press(refreshButtons[2]);
  await fireEvent.press(refreshButtons[3]);

  await waitFor(() => {
    expect(mockApi.getTotpStatus).toHaveBeenCalledTimes(initial.totp + 1);
    expect(mockApi.listPasskeyCredentials).toHaveBeenCalledTimes(initial.passkeys + 1);
    expect(mockApi.listSessions).toHaveBeenCalledTimes(initial.sessions + 1);
    expect(mockApi.listTokens).toHaveBeenCalledTimes(initial.tokens + 1);
  });
});

test('enrolls TOTP with step-up verification and copies recovery codes', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  const shareSpy = jest
    .spyOn(Share, 'share')
    .mockResolvedValue({action: 'sharedAction'} as any);
  await renderWithProviders(<AccountSecurityScreen />);

  expect(await screen.findByText('TOTP is disabled')).toBeOnTheScreen();
  await fireEvent.changeText(
    screen.getByPlaceholderText('e.g. Lanlu Mobile'),
    'Test App',
  );
  const pending = fireEvent.press(screen.getByText('Set up TOTP'));
  await completeStepUp();
  await pending;

  await waitFor(() =>
    expect(mockApi.startTotpEnrollment).toHaveBeenCalledWith('Test App'),
  );
  expect(await screen.findByText('JBSWY3DPEHPK3PXP')).toBeOnTheScreen();
  expect(screen.getByText('Scan QR Code')).toBeOnTheScreen();

  await fireEvent.changeText(
    screen.getByPlaceholderText('Enter 6-digit code'),
    '654321',
  );
  await fireEvent.press(screen.getByText('Confirm & Enable'));
  await waitFor(() =>
    expect(mockApi.confirmTotpEnrollment).toHaveBeenCalledWith({
      challengeId: 'challenge-1',
      code: '654321',
      name: 'Test App',
    }),
  );
  expect(await screen.findByText('AAAA-1111')).toBeOnTheScreen();
  expect(alertSpy).toHaveBeenCalledWith('', 'TOTP has been enabled.');

  await fireEvent.press(screen.getByRole('button', {name: 'Copy'}));
  await waitFor(() =>
    expect(shareSpy).toHaveBeenCalledWith({message: 'AAAA-1111\nBBBB-2222'}),
  );

  await fireEvent.press(screen.getByRole('button', {name: 'Download'}));
  await waitFor(() =>
    expect(mockShareLocalTextFile).toHaveBeenCalledWith(
      'AAAA-1111\nBBBB-2222',
      'txt',
      'lanlu-totp-recovery-codes',
      'Recovery Codes',
    ),
  );
  alertSpy.mockRestore();
  shareSpy.mockRestore();
});

test('regenerates recovery codes and disables TOTP for an enabled account', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  totpStatus = {
    enabled: true,
    credentialName: 'Lanlu Mobile',
    createdAt: '2026-03-01T12:00:00Z',
    recoveryCodesRemaining: 5,
  } as any;
  await renderWithProviders(<AccountSecurityScreen />);

  expect(await screen.findByText('TOTP is enabled')).toBeOnTheScreen();
  expect(screen.getByText(/Recovery codes remaining: 5/)).toBeOnTheScreen();

  await fireEvent.changeText(
    screen.getByPlaceholderText('Enter 6-digit code'),
    '654321',
  );
  const totpLoadsBeforeRegen = mockApi.getTotpStatus.mock.calls.length;
  const regenPending = fireEvent.press(screen.getByText('Regenerate recovery codes'));
  await completeStepUp();
  await regenPending;
  expect(mockApi.regenerateRecoveryCodes).toHaveBeenCalledWith('654321');
  expect(await screen.findByText('CCCC-3333')).toBeOnTheScreen();
  expect(alertSpy).toHaveBeenCalledWith('', 'Recovery codes regenerated.');
  await waitFor(() =>
    expect(mockApi.getTotpStatus.mock.calls.length).toBeGreaterThan(
      totpLoadsBeforeRegen,
    ),
  );

  const totpLoadsBeforeDisable = mockApi.getTotpStatus.mock.calls.length;
  const disablePending = fireEvent.press(screen.getByText('Disable TOTP'));
  await completeStepUp();
  await disablePending;
  expect(mockApi.disableTotp).toHaveBeenCalled();
  expect(alertSpy).toHaveBeenCalledWith('', 'TOTP has been disabled.');
  await waitFor(() =>
    expect(mockApi.getTotpStatus.mock.calls.length).toBeGreaterThan(
      totpLoadsBeforeDisable,
    ),
  );
  alertSpy.mockRestore();
});

test('registers and deletes a passkey through step-up verification', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<AccountSecurityScreen />);
  await screen.findByText('iPhone');

  await fireEvent.changeText(
    screen.getByPlaceholderText('e.g. My iPhone'),
    'My Phone',
  );
  const passkeyLoadsBeforeRegister =
    mockApi.listPasskeyCredentials.mock.calls.length;
  const registerPending = fireEvent.press(screen.getByText('Register passkey'));
  await completeStepUp();
  await registerPending;

  expect(mockApi.getWebauthnRegisterOptions).toHaveBeenCalled();
  expect(mockPasskeyRegister).toHaveBeenCalledWith({challenge: 'abc'});
  expect(mockApi.verifyWebauthnRegistration).toHaveBeenCalledWith({
    challengeId: 'ch-reg',
    name: 'My Phone',
    credential: {id: 'cred-1'},
  });
  expect(alertSpy).toHaveBeenCalledWith('', 'Passkey registered successfully.');
  await waitFor(() =>
    expect(mockApi.listPasskeyCredentials.mock.calls.length).toBeGreaterThan(
      passkeyLoadsBeforeRegister,
    ),
  );

  alertSpy.mockClear();
  const passkeyLoadsBeforeDelete =
    mockApi.listPasskeyCredentials.mock.calls.length;
  await fireEvent.press(screen.getByRole('button', {name: 'Delete iPhone'}));
  expect(alertSpy).toHaveBeenCalledWith(
    'Delete passkey',
    'This passkey will be removed from your account.',
    expect.any(Array),
  );
  const buttons = alertSpy.mock.calls[0][2] as Array<{
    style?: string;
    onPress?: () => Promise<void> | void;
  }>;
  let revokePending: Promise<void> | undefined;
  await act(async () => {
    revokePending = buttons
      .find(button => button.style === 'destructive')
      ?.onPress?.() as Promise<void> | undefined;
  });
  await completeStepUp();
  await act(async () => {
    await revokePending;
  });
  expect(mockApi.revokePasskeyCredential).toHaveBeenCalledWith(11);
  expect(alertSpy).toHaveBeenCalledWith('', 'Passkey deleted.');
  await waitFor(() =>
    expect(mockApi.listPasskeyCredentials.mock.calls.length).toBeGreaterThan(
      passkeyLoadsBeforeDelete,
    ),
  );
  alertSpy.mockRestore();
});

test('revokes other sessions, a session and the current session', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<AccountSecurityScreen />);
  await screen.findByText('Phone');

  const sessionsBeforeRevokeOthers = mockApi.listSessions.mock.calls.length;
  await fireEvent.press(screen.getByText('Revoke other sessions'));
  expect(alertSpy).toHaveBeenCalledWith(
    'Revoke other sessions',
    'This will log out all other devices.',
    expect.any(Array),
  );
  let buttons = alertSpy.mock.calls[alertSpy.mock.calls.length - 1][2] as Array<{
    style?: string;
    onPress?: () => Promise<void> | void;
  }>;
  await act(async () => {
    await buttons.find(button => button.style === 'destructive')?.onPress?.();
  });
  await waitFor(() => expect(mockApi.revokeOtherSessions).toHaveBeenCalled());
  expect(alertSpy).toHaveBeenCalledWith('', 'Other sessions have been revoked.');
  await waitFor(() =>
    expect(mockApi.listSessions.mock.calls.length).toBeGreaterThan(
      sessionsBeforeRevokeOthers,
    ),
  );

  alertSpy.mockClear();
  const sessionsBeforeRevokeOne = mockApi.listSessions.mock.calls.length;
  await fireEvent.press(screen.getByRole('button', {name: 'Revoke Laptop'}));
  expect(alertSpy).toHaveBeenCalledWith(
    'Revoke session',
    'This will log out the device associated with this session.',
    expect.any(Array),
  );
  buttons = alertSpy.mock.calls[0][2] as Array<{
    style?: string;
    onPress?: () => Promise<void> | void;
  }>;
  await act(async () => {
    await buttons.find(button => button.style === 'destructive')?.onPress?.();
  });
  await waitFor(() => expect(mockApi.revokeSession).toHaveBeenCalledWith(2));
  await waitFor(() =>
    expect(mockApi.listSessions.mock.calls.length).toBeGreaterThan(
      sessionsBeforeRevokeOne,
    ),
  );

  alertSpy.mockClear();
  const sessionsBeforeLogoutCurrent = mockApi.listSessions.mock.calls.length;
  await fireEvent.press(screen.getByRole('button', {name: 'Log out Phone'}));
  expect(alertSpy).toHaveBeenCalledWith(
    'Log out this device',
    'You will be logged out on this device.',
    expect.any(Array),
  );
  buttons = alertSpy.mock.calls[0][2] as Array<{
    style?: string;
    onPress?: () => Promise<void> | void;
  }>;
  await act(async () => {
    await buttons.find(button => button.style === 'destructive')?.onPress?.();
  });
  await waitFor(() => expect(mockApi.revokeSession).toHaveBeenCalledWith(1));
  expect(mockSignOut).toHaveBeenCalled();
  expect(mockApi.listSessions.mock.calls.length).toBe(
    sessionsBeforeLogoutCurrent,
  );
  alertSpy.mockRestore();
});

test('creates and revokes an API token', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<AccountSecurityScreen />);
  await screen.findByText('CI');

  await fireEvent.changeText(
    screen.getByPlaceholderText('e.g. CI token'),
    'Deploy',
  );
  const tokenLoadsBeforeCreate = mockApi.listTokens.mock.calls.length;
  await fireEvent.press(screen.getByText('Create token'));
  await waitFor(() => expect(mockApi.createToken).toHaveBeenCalledWith('Deploy'));
  expect(await screen.findByText('lanlu_tok_secret')).toBeOnTheScreen();
  expect(screen.getByText('New Token')).toBeOnTheScreen();
  await waitFor(() =>
    expect(mockApi.listTokens.mock.calls.length).toBeGreaterThan(
      tokenLoadsBeforeCreate,
    ),
  );

  alertSpy.mockClear();
  const tokenLoadsBeforeRevoke = mockApi.listTokens.mock.calls.length;
  await fireEvent.press(screen.getByRole('button', {name: 'Revoke CI'}));
  expect(alertSpy).toHaveBeenCalledWith(
    'Revoke token',
    'This action cannot be undone. Applications using this token will lose access.',
    expect.any(Array),
  );
  const buttons = alertSpy.mock.calls[0][2] as Array<{
    style?: string;
    onPress?: () => Promise<void> | void;
  }>;
  await act(async () => {
    await buttons.find(button => button.style === 'destructive')?.onPress?.();
  });
  await waitFor(() => expect(mockApi.revokeToken).toHaveBeenCalledWith(5));
  await waitFor(() =>
    expect(mockApi.listTokens.mock.calls.length).toBeGreaterThan(
      tokenLoadsBeforeRevoke,
    ),
  );
  alertSpy.mockRestore();
});

test('creates a token with selected permissions and edits token permissions', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<AccountSecurityScreen />);
  await screen.findByText('CI');

  const readCheckbox = screen.getByRole('checkbox', {name: 'Read data'});
  const writeCheckbox = screen.getByRole('checkbox', {name: 'Write data'});
  expect(readCheckbox).toBeChecked();
  expect(writeCheckbox).toBeChecked();

  await fireEvent.press(writeCheckbox);
  expect(screen.getByRole('checkbox', {name: 'Write data'})).not.toBeChecked();

  await fireEvent.changeText(
    screen.getByPlaceholderText('e.g. CI token'),
    'Restricted',
  );
  await fireEvent.press(screen.getByText('Create token'));
  await waitFor(() =>
    expect(mockApi.createToken).toHaveBeenCalledWith('Restricted', ['read']),
  );
  expect(await screen.findByText('lanlu_tok_secret')).toBeOnTheScreen();

  alertSpy.mockClear();
  await fireEvent.press(
    screen.getByRole('button', {name: 'Edit permissions CI'}),
  );
  const readCheckboxes = screen.getAllByRole('checkbox', {name: 'Read data'});
  await fireEvent.press(readCheckboxes[readCheckboxes.length - 1]);
  await fireEvent.press(
    screen.getByRole('button', {name: 'Save permissions'}),
  );
  await waitFor(() =>
    expect(mockApi.updateTokenPermissions).toHaveBeenCalledWith(5, ['write']),
  );
  await waitFor(() =>
    expect(alertSpy).toHaveBeenCalledWith('', 'Token permissions updated'),
  );
  alertSpy.mockRestore();
});

test('picks, uploads an avatar and refreshes the profile', async () => {
  launchImageLibrary.mockResolvedValue({
    assets: [{uri: 'file:///avatar.jpg', fileName: 'avatar.jpg', type: 'image/jpeg'}],
  });
  const fetchSpy = jest.spyOn(globalThis, 'fetch').mockResolvedValue({
    ok: true,
    blob: async () => ({size: 4, type: 'image/jpeg', slice: () => ({})}),
  } as any);
  mockApiClient.get
    .mockResolvedValueOnce({data: {id: 42, status: 'running'}})
    .mockResolvedValueOnce({data: {id: 42, status: 'completed'}});

  await renderWithProviders(<AccountSecurityScreen />);
  await screen.findByText('alice');

  await fireEvent.press(screen.getByText('Change Avatar'));
  expect(await screen.findByText('Edit Avatar')).toBeOnTheScreen();
  await fireEvent.press(screen.getByText('Upload'));

  await waitFor(() => expect(mockRefreshMe).toHaveBeenCalled());
  expect(mockApiClient.post).toHaveBeenCalledWith(
    '/api/assets/upload/init',
    expect.objectContaining({
      filename: 'avatar.jpg',
      target_type: 'user_avatar',
      overwrite: true,
    }),
  );
  expect(mockApiClient.put).toHaveBeenCalled();
  fetchSpy.mockRestore();
});
