import React from 'react';
import {fireEvent, screen, waitFor} from '@testing-library/react-native';

import {ReaderScreen} from '../../src/screens/ReaderScreen';
import {useOfflineArchiveStore} from '../../src/stores/offlineArchiveStore';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockGoBack = jest.fn();
const mockNavigate = jest.fn();
const mockPush = jest.fn();
const mockFetchArchiveFiles = jest.fn();
const mockFetchArchiveMetadata = jest.fn();
const mockFetchArchiveRelated = jest.fn();
const mockFetchTankoubonsForArchive = jest.fn();
const mockSetArchiveFavorite = jest.fn();
const mockUpdateArchiveProgress = jest.fn();
const mockSaveReaderSettings = jest.fn();
const mockSaveArchiveReadingMode = jest.fn();
const mockSetKeepScreenOn = jest.fn();
const mockSetSystemBarsHidden = jest.fn();
const mockSetSystemBarTheme = jest.fn();
const mockProbeMediaPage = jest.fn();
const mockAppendDiagnosticLog = jest.fn((..._args: unknown[]) => Promise.resolve());

jest.mock('../../src/auth/AuthContext', () => ({
  useAuth: () => ({
    activeServer: {id: 'server-1', name: 'Home NAS', baseUrl: 'https://lanlu.test'},
    isOffline: false,
  }),
}));

jest.mock('../../src/debug/errorBridge', () => ({
  reportDebug: jest.fn(),
}));

jest.mock('../../src/storage/diagnostics', () => {
  const actual = jest.requireActual('../../src/storage/diagnostics');
  return {
    ...actual,
    appendDiagnosticLog: (...args: unknown[]) => mockAppendDiagnosticLog(...args),
  };
});

jest.mock('../../src/storage/preferences', () => {
  const actual = jest.requireActual('../../src/storage/preferences');
  return {
    ...actual,
    loadReaderSettings: jest.fn(async () => ({...actual.DEFAULT_READER_SETTINGS})),
    loadReaderSettingsSync: jest.fn(() => ({...actual.DEFAULT_READER_SETTINGS})),
    loadArchiveReadingMode: jest.fn(() => null),
    saveReaderSettings: (...args: unknown[]) => mockSaveReaderSettings(...args),
    saveArchiveReadingMode: (...args: unknown[]) => mockSaveArchiveReadingMode(...args),
  };
});

jest.mock('../../src/api/client', () => {
  const actual = jest.requireActual('../../src/api/client');
  return {
    ...actual,
    buildAuthorizedUri: jest.fn(async (url: string) => ({
      uri: url,
      headers: undefined,
      token: undefined,
    })),
    buildAuthorizedImageSource: jest.fn(async () => null),
    apiClient: {get: jest.fn(), post: jest.fn(), put: jest.fn()},
  };
});

jest.mock('../../src/api/lanlu', () => {
  const actual = jest.requireActual('../../src/api/lanlu');
  return {
    ...actual,
    fetchArchiveFiles: (...args: unknown[]) => mockFetchArchiveFiles(...args),
    fetchArchiveMetadata: (...args: unknown[]) => mockFetchArchiveMetadata(...args),
    fetchArchiveRelated: (...args: unknown[]) => mockFetchArchiveRelated(...args),
    fetchTankoubonsForArchive: (...args: unknown[]) => mockFetchTankoubonsForArchive(...args),
    setArchiveFavorite: (...args: unknown[]) => mockSetArchiveFavorite(...args),
    updateArchiveProgress: (...args: unknown[]) => mockUpdateArchiveProgress(...args),
    probeMediaPage: (...args: unknown[]) => mockProbeMediaPage(...args),
  };
});

jest.mock('../../src/native/LanluMediaProxy', () => ({
  createLocalSubtitleFile: jest.fn(),
  createProxiedMediaUrl: jest.fn(async () => null),
  createProxiedPageUrl: jest.fn(async () => null),
  isLanluMediaProxyAvailable: jest.fn(() => false),
  prefetchLongImage: jest.fn(),
  setKeepScreenOn: (...args: unknown[]) => mockSetKeepScreenOn(...args),
  setSystemBarsHidden: (...args: unknown[]) => mockSetSystemBarsHidden(...args),
  shareLocalTextFile: jest.fn(),
}));

jest.mock('../../src/native/LanluLongImage', () => {
  const ReactLib = require('react');
  const {View} = require('react-native');
  return {
    LanluLongImage: (props: any) => ReactLib.createElement(View, props),
    isLanluLongImageAvailable: false,
  };
});

jest.mock('../../src/native/SystemBars', () => ({
  setSystemBarTheme: (...args: unknown[]) => mockSetSystemBarTheme(...args),
}));

jest.mock('../../src/native/ColorFilteredView', () => {
  const ReactLib = require('react');
  const {View} = require('react-native');
  return {
    ColorFilteredView: (props: any) => ReactLib.createElement(View, props),
  };
});

const pages = [
  {id: 'p1', path: '/pages/1.jpg', type: 'image', metadata: {width: 800, height: 1200}},
  {id: 'p2', path: '/pages/2.jpg', type: 'image', metadata: {width: 800, height: 1200}},
  {id: 'p3', path: '/pages/3.jpg', type: 'image', metadata: {width: 800, height: 1200}},
];

const metadata = {
  arcid: 'aid',
  title: 'Frieren',
  isfavorite: false,
  pagecount: 3,
};

const navigation = {
  goBack: mockGoBack,
  navigate: mockNavigate,
  push: mockPush,
} as any;

function renderReader(params: Record<string, unknown> = {}) {
  return renderWithProviders(
    <ReaderScreen
      navigation={navigation}
      route={{
        key: 'reader',
        name: 'Reader',
        params: {archiveId: 'aid', initialPage: 2, ...params},
      } as any}
    />,
  );
}

beforeEach(() => {
  jest.clearAllMocks();
  useOfflineArchiveStore.setState({archives: {}, lastServerId: null});
  mockFetchArchiveFiles.mockResolvedValue(pages);
  mockFetchArchiveMetadata.mockResolvedValue(metadata);
  mockFetchArchiveRelated.mockResolvedValue([]);
  mockFetchTankoubonsForArchive.mockResolvedValue([]);
  mockSetArchiveFavorite.mockResolvedValue(undefined);
  mockUpdateArchiveProgress.mockResolvedValue(undefined);
  mockSaveReaderSettings.mockResolvedValue(undefined);
  mockProbeMediaPage.mockResolvedValue({status: 200, headers: {}});
});

test('loads pages and navigates pages, mode, favorite and sidebar', async () => {
  await renderReader();

  expect(await screen.findByText('LTR')).toBeOnTheScreen();
  expect(screen.getAllByText('2 / 3').length).toBeGreaterThan(0);

  await fireEvent.press(screen.getByRole('button', {name: 'Back'}));
  expect(mockGoBack).toHaveBeenCalled();

  await fireEvent.press(screen.getByRole('button', {name: 'Favorite'}));
  await waitFor(() =>
    expect(mockSetArchiveFavorite).toHaveBeenCalledWith(metadata, true),
  );
  expect(
    screen.getByRole('button', {name: 'Favorited'}),
  ).toBeOnTheScreen();

  await fireEvent.press(screen.getByRole('button', {name: 'Next'}));
  await waitFor(() =>
    expect(screen.getAllByText('3 / 3').length).toBeGreaterThan(0),
  );

  await fireEvent.press(screen.getByRole('button', {name: 'Previous'}));
  await waitFor(() =>
    expect(screen.getAllByText('2 / 3').length).toBeGreaterThan(0),
  );

  await fireEvent.press(screen.getByText('LTR'));
  await waitFor(() =>
    expect(mockSaveArchiveReadingMode).toHaveBeenCalledWith('aid', 'single-rtl'),
  );
  expect(screen.getByText('RTL')).toBeOnTheScreen();
  expect(mockSaveReaderSettings).toHaveBeenCalledWith(
    expect.objectContaining({readingMode: 'single-rtl'}),
  );

  await fireEvent.press(screen.getByRole('button', {name: 'Pages'}));
  expect(await screen.findByText('Thumbnails')).toBeOnTheScreen();
  await fireEvent.press(screen.getByRole('button', {name: 'Page 3'}));
  await waitFor(() =>
    expect(mockUpdateArchiveProgress).toHaveBeenCalledWith('aid', 3),
  );
});

test('changes reader settings from the settings drawer', async () => {
  await renderReader();
  await screen.findByText('LTR');

  await fireEvent.press(screen.getByRole('button', {name: 'Reader settings'}));
  expect(await screen.findByText('Quick toggles')).toBeOnTheScreen();

  const doublePage = screen.getByRole('switch', {name: 'Double page'});
  expect(doublePage.props.accessibilityState.checked).toBe(false);
  await fireEvent.press(doublePage);
  expect(
    screen.getByRole('switch', {name: 'Double page'}).props.accessibilityState
      .checked,
  ).toBe(true);

  await fireEvent.press(screen.getByRole('switch', {name: 'Split cover'}));
  await fireEvent.press(screen.getByRole('switch', {name: 'Grayscale'}));
  expect(
    screen.getByRole('switch', {name: 'Split cover'}).props.accessibilityState
      .checked,
  ).toBe(true);
  expect(
    screen.getByRole('switch', {name: 'Grayscale'}).props.accessibilityState
      .checked,
  ).toBe(true);

  await waitFor(() =>
    expect(mockSaveReaderSettings).toHaveBeenCalledWith(
      expect.objectContaining({
        doublePage: true,
        splitCover: true,
        grayscale: true,
      }),
    ),
  );

  await fireEvent.press(screen.getByText('Tap zones'));
  expect(screen.getByText('L-shaped')).toBeOnTheScreen();
  await fireEvent.press(screen.getByText('Brightness'));
  expect(screen.getByText('125%')).toBeOnTheScreen();

  await fireEvent.press(screen.getByText('RTL'));
  await waitFor(() =>
    expect(mockSaveArchiveReadingMode).toHaveBeenCalledWith('aid', 'single-rtl'),
  );

  await fireEvent.press(screen.getByText('Webtoon'));
  await waitFor(() =>
    expect(mockSaveArchiveReadingMode).toHaveBeenCalledWith('aid', 'webtoon'),
  );
  expect(screen.getByText('Crop webtoon borders')).toBeOnTheScreen();
  expect(mockSaveReaderSettings).toHaveBeenCalledWith(
    expect.objectContaining({readingMode: 'webtoon', doublePage: false}),
  );
});

test('controls audio playback lanes, sources and lyrics sheet', async () => {
  mockFetchArchiveFiles.mockResolvedValue([
    {
      id: 'a1',
      path: '/audio/track.mp3',
      type: 'audio',
      title: 'Track One',
      metadata: {
        attachments: [
          {slot: 'lyrics', name: 'Track Lyrics', order_index: 0},
        ],
      },
      sources: [
        {id: 's1', path: '/audio/track.mp3', type: 'audio'},
        {id: 's2', path: '/audio/alt.mp3', type: 'audio'},
      ],
    },
  ]);
  await renderReader({initialPage: 1});

  expect(await screen.findByText('LTR')).toBeOnTheScreen();
  expect(
    (await screen.findAllByRole('button', {name: 'Pause'})).length,
  ).toBeGreaterThan(0);

  await fireEvent.press(screen.getAllByRole('button', {name: 'Pause'})[0]);
  await waitFor(() =>
    expect(screen.getAllByRole('button', {name: 'Play'}).length).toBeGreaterThan(0),
  );
  await fireEvent.press(screen.getAllByRole('button', {name: 'Play'})[0]);
  await waitFor(() =>
    expect(screen.getAllByRole('button', {name: 'Pause'}).length).toBeGreaterThan(0),
  );

  mockAppendDiagnosticLog.mockClear();
  await fireEvent.press(screen.getAllByRole('button', {name: 'Back 5s'})[0]);
  await waitFor(() =>
    expect(mockAppendDiagnosticLog).toHaveBeenCalledWith(
      'media.seek.skipped',
      expect.objectContaining({reason: expect.stringContaining('back')}),
    ),
  );
  mockAppendDiagnosticLog.mockClear();
  await fireEvent.press(screen.getAllByRole('button', {name: 'Forward 5s'})[0]);
  await waitFor(() =>
    expect(mockAppendDiagnosticLog).toHaveBeenCalledWith(
      'media.seek.skipped',
      expect.objectContaining({reason: expect.stringContaining('forward')}),
    ),
  );

  await fireEvent.press(screen.getByRole('button', {name: 'Source 1/2'}));
  expect(await screen.findByText('Switch Source')).toBeOnTheScreen();
  await fireEvent.press(screen.getByRole('button', {name: 'Source 2/2'}));
  await waitFor(() =>
    expect(screen.getAllByRole('button', {name: 'Source 2/2'})).toHaveLength(2),
  );

  await fireEvent.press(screen.getByRole('button', {name: 'Lyrics'}));
  expect(await screen.findByText('Off')).toBeOnTheScreen();
  const offOption = screen.getAllByRole('button', {name: 'Off'})[0];
  expect(offOption.props.accessibilityState.selected).toBe(false);
  const lyricsOption = screen.getByRole('button', {
    name: 'Lyrics · Track Lyrics',
  });
  expect(lyricsOption.props.accessibilityState.selected).toBe(true);
  await fireEvent.press(offOption);
  await waitFor(() =>
    expect(
      screen.getAllByRole('button', {name: 'Off'})[0].props.accessibilityState
        .selected,
    ).toBe(true),
  );

  await fireEvent.press(screen.getByRole('button', {name: 'Book'}));
  expect(screen.getByRole('button', {name: 'Next'})).toBeOnTheScreen();
  await fireEvent.press(screen.getByRole('button', {name: 'Audio'}));
  expect(screen.getByRole('button', {name: 'Audio'})).toBeOnTheScreen();
  expect(screen.queryByRole('button', {name: 'Next'})).toBeNull();
});

test('shows a load error and retries', async () => {
  mockFetchArchiveFiles.mockRejectedValueOnce(new Error('network down'));
  await renderReader();

  expect(await screen.findByText('Could not load reader')).toBeOnTheScreen();
  expect(screen.getByText(/network down/)).toBeOnTheScreen();

  await fireEvent.press(screen.getByText('Retry'));
  expect(await screen.findByText('LTR')).toBeOnTheScreen();
  expect(mockFetchArchiveFiles).toHaveBeenCalledTimes(2);
});
