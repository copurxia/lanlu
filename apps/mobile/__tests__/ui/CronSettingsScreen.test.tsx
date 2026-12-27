import React from 'react';
import {Alert} from 'react-native';
import {fireEvent, screen, waitFor} from '@testing-library/react-native';

import {CronSettingsScreen} from '../../src/screens/CronSettingsScreen';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGoBack = jest.fn();
const mockGetCronStatus = jest.fn();
const mockStartCron = jest.fn();
const mockStopCron = jest.fn();
const mockListCronTasks = jest.fn();
const mockCreateCronTask = jest.fn();
const mockUpdateCronTask = jest.fn();
const mockDeleteCronTask = jest.fn();
const mockTriggerCronTask = jest.fn();
const mockEnableCronTask = jest.fn();
const mockDisableCronTask = jest.fn();

jest.mock('@react-navigation/native', () => ({
  useNavigation: () => ({goBack: mockGoBack}),
}));

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({isOffline: false}),
}));

jest.mock('../../src/api/admin', () => ({
  getCronStatus: (...args: unknown[]) => mockGetCronStatus(...args),
  startCron: (...args: unknown[]) => mockStartCron(...args),
  stopCron: (...args: unknown[]) => mockStopCron(...args),
  listCronTasks: (...args: unknown[]) => mockListCronTasks(...args),
  createCronTask: (...args: unknown[]) => mockCreateCronTask(...args),
  updateCronTask: (...args: unknown[]) => mockUpdateCronTask(...args),
  deleteCronTask: (...args: unknown[]) => mockDeleteCronTask(...args),
  triggerCronTask: (...args: unknown[]) => mockTriggerCronTask(...args),
  enableCronTask: (...args: unknown[]) => mockEnableCronTask(...args),
  disableCronTask: (...args: unknown[]) => mockDisableCronTask(...args),
}));

const scheduledTask = {
  id: 7,
  name: 'Nightly scan',
  cronExpression: '0 0 * * *',
  taskType: 'scan',
  enabled: true,
  priority: 1,
  timeoutSeconds: 60,
  runCount: 2,
  lastRunSuccess: true,
};

let cronStatus = {running: false, totalTasks: 1, enabledTasks: 1};

beforeEach(() => {
  jest.clearAllMocks();
  cronStatus = {running: false, totalTasks: 1, enabledTasks: 1};
  mockGetCronStatus.mockImplementation(async () => cronStatus);
  mockListCronTasks.mockResolvedValue({tasks: [scheduledTask]});
  mockStartCron.mockImplementation(async () => {
    cronStatus = {running: true, totalTasks: 1, enabledTasks: 1};
  });
  mockStopCron.mockImplementation(async () => {
    cronStatus = {running: false, totalTasks: 1, enabledTasks: 1};
  });
  mockCreateCronTask.mockResolvedValue(undefined);
  mockUpdateCronTask.mockResolvedValue(undefined);
  mockDeleteCronTask.mockResolvedValue(undefined);
  mockTriggerCronTask.mockResolvedValue(undefined);
  mockEnableCronTask.mockResolvedValue(undefined);
  mockDisableCronTask.mockResolvedValue(undefined);
});

test('starts and stops the scheduler', async () => {
  await renderWithProviders(<CronSettingsScreen />);
  expect(await screen.findByText('Stopped')).toBeOnTheScreen();

  await fireEvent.press(screen.getByRole('button', {name: 'Start'}));
  await waitFor(() => expect(mockStartCron).toHaveBeenCalledTimes(1));
  expect(await screen.findByText('Running')).toBeOnTheScreen();

  await fireEvent.press(screen.getByRole('button', {name: 'Stop'}));
  await waitFor(() => expect(mockStopCron).toHaveBeenCalledTimes(1));
  expect(await screen.findByText('Stopped')).toBeOnTheScreen();
});

test('creates a scheduled task from the modal form', async () => {
  await renderWithProviders(<CronSettingsScreen />);
  await screen.findByText('Nightly scan');

  await fireEvent.press(screen.getByRole('button', {name: 'Create task'}));
  expect(await screen.findByText('Create task')).toBeOnTheScreen();
  await fireEvent.changeText(screen.getByLabelText('Name'), 'Backup');
  await fireEvent.changeText(
    screen.getByLabelText('Cron Expression'),
    '0 2 * * *',
  );
  await fireEvent.changeText(screen.getByLabelText('Task Type'), 'backup');
  await fireEvent.changeText(screen.getByLabelText('Priority'), '5');
  await fireEvent.changeText(screen.getByLabelText('Timeout (seconds)'), '120');
  await fireEvent.press(screen.getByRole('button', {name: 'Save'}));

  await waitFor(() =>
    expect(mockCreateCronTask).toHaveBeenCalledWith({
      name: 'Backup',
      cronExpression: '0 2 * * *',
      taskType: 'backup',
      enabled: true,
      priority: 5,
      timeoutSeconds: 120,
    }),
  );
  expect(mockListCronTasks).toHaveBeenCalledTimes(2);
  await waitFor(() => expect(screen.queryByLabelText('Cron Expression')).toBeNull());
});

test('edits an existing task and runs row actions', async () => {
  const alertSpy = jest.spyOn(Alert, 'alert').mockImplementation(() => {});
  await renderWithProviders(<CronSettingsScreen />);
  await screen.findByText('Nightly scan');

  await fireEvent.press(screen.getByText('Nightly scan'));
  expect(await screen.findByText('Edit task')).toBeOnTheScreen();
  await fireEvent.changeText(screen.getByLabelText('Name'), 'Renamed scan');
  await fireEvent.press(screen.getByRole('button', {name: 'Save'}));
  await waitFor(() =>
    expect(mockUpdateCronTask).toHaveBeenCalledWith(7, {
      name: 'Renamed scan',
      cronExpression: '0 0 * * *',
      taskType: 'scan',
      enabled: true,
      priority: 1,
      timeoutSeconds: 60,
    }),
  );

  await waitFor(() => expect(screen.queryByLabelText('Cron Expression')).toBeNull());
  await fireEvent.press(await screen.findByRole('switch'));
  await waitFor(() => expect(mockDisableCronTask).toHaveBeenCalledWith(7));

  await fireEvent.press(screen.getByRole('button', {name: 'Trigger'}));
  await waitFor(() => expect(mockTriggerCronTask).toHaveBeenCalledWith(7));
  expect(alertSpy).toHaveBeenCalledWith('Success', 'Task triggered');

  await fireEvent.press(screen.getByRole('button', {name: 'Delete'}));
  const deleteCall = alertSpy.mock.calls.find(call => call[0] === 'Confirm');
  expect(deleteCall).toBeDefined();
  const confirm = deleteCall?.[2]?.find(button => button.style === 'destructive');
  expect(confirm).toBeDefined();
  confirm?.onPress?.();
  await waitFor(() => expect(mockDeleteCronTask).toHaveBeenCalledWith(7));
  alertSpy.mockRestore();
});
