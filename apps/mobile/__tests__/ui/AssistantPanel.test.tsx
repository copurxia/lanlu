import React from 'react';
import {Text, TouchableOpacity} from 'react-native';
import {fireEvent, screen, waitFor} from '@testing-library/react-native';

import {AssistantProvider, useAssistant} from '../../src/assistant/AssistantContext';
import {AssistantPanel} from '../../src/components/assistant/AssistantPanel';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGetStatus = jest.fn();
const mockStreamChat = jest.fn();
const mockOpenArchive = jest.fn();

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({status: 'authenticated', activeServer: {id: 's1'}}),
}));

jest.mock('../../src/api/assistant', () => ({
  AssistantService: {
    getStatus: (...args: unknown[]) => mockGetStatus(...args),
    streamChat: (...args: unknown[]) => mockStreamChat(...args),
  },
}));

function Harness() {
  const assistant = useAssistant();
  return (
    <>
      <Text>{assistant.available ? 'ready' : 'not-ready'}</Text>
      <TouchableOpacity accessibilityLabel="open-assistant" onPress={assistant.openPanel}>
        <Text>open</Text>
      </TouchableOpacity>
      <AssistantPanel onOpenArchive={mockOpenArchive} />
    </>
  );
}

beforeEach(() => {
  jest.clearAllMocks();
  mockGetStatus.mockResolvedValue({
    enabled: true,
    configured: true,
    available: true,
    model: 'gpt-test',
  });
  mockStreamChat.mockImplementation(async (_payload: unknown, handlers: any) => {
    handlers.onStep({
      stage: 'thinking',
      round: 1,
      tool: '',
      arguments: '',
      ok: true,
      resultPreview: '',
      attachments: [],
    });
    handlers.onStep({
      stage: 'tool_start',
      round: 1,
      tool: 'lanlu_search',
      arguments: '{"query":"alpha"}',
      ok: true,
      resultPreview: '',
      attachments: [],
    });
    const attachment = {
      kind: 'archive',
      id: 'arc-1',
      title: 'Alpha',
      summary: 'Alpha summary',
      tags: 'Action',
      coverAssetId: 0,
      pagecount: 12,
    };
    handlers.onStep({
      stage: 'tool_end',
      round: 1,
      tool: 'lanlu_search',
      arguments: '',
      ok: true,
      resultPreview: 'found 1',
      attachments: [attachment],
    });
    handlers.onDelta('Hello');
    handlers.onDelta(' world');
    handlers.onDone(['lanlu_search'], [attachment]);
  });
});

test('opens the assistant panel, streams a reply, and shows tool steps and attachments', async () => {
  await renderWithProviders(
    <AssistantProvider>
      <Harness />
    </AssistantProvider>,
  );

  expect(await screen.findByText('ready')).toBeOnTheScreen();
  await fireEvent.press(screen.getByLabelText('open-assistant'));

  expect(await screen.findByText('AI Assistant')).toBeOnTheScreen();
  expect(screen.getByText('gpt-test')).toBeOnTheScreen();
  expect(screen.getByText('How many archives are in the library?')).toBeOnTheScreen();

  await fireEvent.changeText(
    screen.getByLabelText('Ask a question. Enter to send, Shift+Enter for a new line'),
    'how many archives',
  );
  await fireEvent.press(screen.getByRole('button', {name: 'Send'}));

  await waitFor(() => expect(mockStreamChat).toHaveBeenCalled());
  expect(mockStreamChat).toHaveBeenCalledWith(
    expect.objectContaining({message: 'how many archives', history: []}),
    expect.any(Object),
    expect.anything(),
  );

  expect(await screen.findByText('Hello world')).toBeOnTheScreen();
  expect(await screen.findByText('Process · 2 steps')).toBeOnTheScreen();
  expect(screen.getByText('Related works (1)')).toBeOnTheScreen();
  expect(screen.getByText('Alpha')).toBeOnTheScreen();

  await fireEvent.press(screen.getByRole('button', {name: 'Process · 2 steps'}));
  expect(await screen.findByText('Step 1 · thinking')).toBeOnTheScreen();
  expect(screen.getByText(/Step 1 · calling Search archives/)).toBeOnTheScreen();
  expect(screen.getByText('Show result')).toBeOnTheScreen();

  await fireEvent.press(screen.getByRole('button', {name: 'Alpha'}));
  expect(mockOpenArchive).toHaveBeenCalledWith('arc-1');

  await fireEvent.press(screen.getByRole('button', {name: 'Clear conversation'}));
  expect(await screen.findByText('How can I help?')).toBeOnTheScreen();
});
