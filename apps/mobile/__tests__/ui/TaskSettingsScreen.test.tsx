import React from 'react';
import {fireEvent, screen, waitFor} from '@testing-library/react-native';

import {TaskSettingsScreen} from '../../src/screens/TaskSettingsScreen';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGoBack = jest.fn();
const mockListTasks = jest.fn();
const mockCancelTask = jest.fn();
const mockRetryTask = jest.fn();

jest.mock('@react-navigation/native', () => ({
  useNavigation: () => ({goBack: mockGoBack}),
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({isOffline: false}),
}));

jest.mock('../../src/api/admin', () => ({
  adminListTasks: (...args: unknown[]) => mockListTasks(...args),
  adminCancelTask: (...args: unknown[]) => mockCancelTask(...args),
  adminRetryTask: (...args: unknown[]) => mockRetryTask(...args),
}));

const runningTask = {
  id: 1,
  name: 'Scan library',
  status: 'running',
  message: 'still working',
  taskType: 'scan',
  progress: 50,
};
const longMessage = `${'working detail '.repeat(10)}\nlast line`;
const failedTask = {
  id: 2,
  name: 'Fetch metadata',
  status: 'failed',
  message: longMessage,
  result: {error: 'boom'},
};

beforeEach(() => {
  jest.clearAllMocks();
  mockListTasks.mockResolvedValue({
    tasks: [runningTask, failedTask],
    total: 2,
    totalPages: 2,
  });
  mockCancelTask.mockResolvedValue(undefined);
  mockRetryTask.mockResolvedValue(undefined);
});

test('filters by status, refreshes, and paginates', async () => {
  await renderWithProviders(<TaskSettingsScreen />);
  expect(await screen.findByText('Scan library')).toBeOnTheScreen();
  expect(screen.getByText('Fetch metadata')).toBeOnTheScreen();

  await fireEvent.press(screen.getByRole('button', {name: /^Failed/}));
  await waitFor(() =>
    expect(mockListTasks).toHaveBeenCalledWith({
      page: 1,
      pageSize: 20,
      status: 'failed',
    }),
  );

  await fireEvent.press(screen.getByRole('button', {name: 'Refresh'}));
  await waitFor(() => expect(mockListTasks).toHaveBeenCalledTimes(3));

  await fireEvent.press(screen.getByRole('button', {name: 'Next'}));
  await waitFor(() =>
    expect(mockListTasks).toHaveBeenCalledWith({
      page: 2,
      pageSize: 20,
      status: 'failed',
    }),
  );
});

test('cancels, retries, and inspects task results', async () => {
  await renderWithProviders(<TaskSettingsScreen />);
  await screen.findByText('Scan library');

  await fireEvent.press(screen.getByRole('button', {name: 'Cancel'}));
  await waitFor(() => expect(mockCancelTask).toHaveBeenCalledWith(1));

  await fireEvent.press(screen.getByRole('button', {name: 'Retry'}));
  await waitFor(() => expect(mockRetryTask).toHaveBeenCalledWith(2));

  await fireEvent.press(screen.getByRole('button', {name: 'View result'}));
  expect(await screen.findByText(/"error": "boom"/)).toBeOnTheScreen();
  await fireEvent.press(screen.getByRole('button', {name: 'Close'}));
  await waitFor(() =>
    expect(screen.queryByText(/"error": "boom"/)).not.toBeOnTheScreen(),
  );
});

test('expands and collapses long task logs', async () => {
  mockListTasks.mockResolvedValueOnce({
    tasks: [failedTask],
    total: 1,
    totalPages: 1,
  });
  await renderWithProviders(<TaskSettingsScreen />);

  expect(await screen.findByText('last line')).toBeOnTheScreen();
  await fireEvent.press(screen.getByRole('button', {name: 'Show log'}));
  expect(screen.getByText('Hide log')).toBeOnTheScreen();
  expect(screen.getByText(longMessage)).toBeOnTheScreen();
  await fireEvent.press(screen.getByRole('button', {name: 'Hide log'}));
  expect(screen.getByText('Show log')).toBeOnTheScreen();
});
