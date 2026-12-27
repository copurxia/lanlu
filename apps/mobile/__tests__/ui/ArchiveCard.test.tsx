import React from 'react';
import {act, fireEvent, screen, waitFor} from '@testing-library/react-native';

import {ArchiveCard} from '../../src/components/ArchiveCard';
import {renderWithProviders} from '../../testing/renderWithProviders';

const mockSetArchiveFavorite = jest.fn();
const mockSetTankoubonFavorite = jest.fn();

jest.mock('../../src/api/client', () => {
  const actual = jest.requireActual('../../src/api/client');
  return {
    ...actual,
    buildAuthorizedAssetImageSource: jest.fn(() => Promise.resolve(undefined)),
  };
});

jest.mock('../../src/api/lanlu', () => {
  const actual = jest.requireActual('../../src/api/lanlu');
  return {
    ...actual,
    setArchiveFavorite: (...args: unknown[]) => mockSetArchiveFavorite(...args),
    setTankoubonFavorite: (...args: unknown[]) => mockSetTankoubonFavorite(...args),
  };
});

const archive = {
  arcid: '101',
  title: 'Frieren',
  description: 'Elf journey',
  tags: 'genre:fantasy,adventure',
  pagecount: 10,
  progress: 5,
  isnew: true,
  isfavorite: false,
};

beforeEach(() => {
  jest.clearAllMocks();
  mockSetArchiveFavorite.mockResolvedValue(undefined);
  mockSetTankoubonFavorite.mockResolvedValue(undefined);
});

test('opens detail/reader, selects and long-presses cards', async () => {
  const onOpenDetail = jest.fn();
  const onOpenReader = jest.fn();
  const onToggleSelect = jest.fn();
  const onLongPress = jest.fn();
  await renderWithProviders(
    <ArchiveCard
      archive={archive as any}
      onOpenDetail={onOpenDetail}
      onOpenReader={onOpenReader}
      selectable
      selectionMode={false}
      selected={false}
      onToggleSelect={onToggleSelect}
      onLongPress={onLongPress}
    />,
  );

  expect(screen.getByText('Frieren')).toBeOnTheScreen();
  expect(screen.getByText('NEW')).toBeOnTheScreen();

  await fireEvent.press(screen.getByText('Frieren'));
  expect(onOpenDetail).toHaveBeenCalled();

  await fireEvent.press(screen.getByText('No Cover'));
  expect(onOpenReader).toHaveBeenCalled();

  await fireEvent(screen.getByText('Frieren'), 'longPress');
  expect(onLongPress).toHaveBeenCalled();
});

test('selects a card while selection mode is active', async () => {
  const onToggleSelect = jest.fn();
  const onOpenDetail = jest.fn();
  await renderWithProviders(
    <ArchiveCard
      archive={archive as any}
      onOpenDetail={onOpenDetail}
      selectable
      selectionMode
      selected={false}
      onToggleSelect={onToggleSelect}
    />,
  );

  await fireEvent.press(screen.getByText('Frieren'));
  expect(onToggleSelect).toHaveBeenCalledWith(true);
  expect(onOpenDetail).not.toHaveBeenCalled();
});

test('reveals tag overlay and favorite action after pressing the cover', async () => {
  const onTagPress = jest.fn();
  const onChanged = jest.fn();
  await renderWithProviders(
    <ArchiveCard
      archive={archive as any}
      onTagPress={onTagPress}
      onChanged={onChanged}
    />,
  );

  expect(screen.queryByRole('button', {name: 'Add favorite'})).toBeNull();
  const cover = screen.getByText('No Cover');
  await fireEvent(cover, 'pressIn');
  await act(async () => {
    await new Promise<void>(resolve => setTimeout(resolve, 500));
  });
  await fireEvent(cover, 'pressOut');

  const favoriteButton = await screen.findByRole('button', {
    name: 'Add favorite',
  });
  expect(favoriteButton).toBeOnTheScreen();

  await fireEvent.press(favoriteButton);
  await waitFor(() =>
    expect(mockSetArchiveFavorite).toHaveBeenCalledWith(archive, true),
  );
  expect(onChanged).toHaveBeenCalled();

  const coverAgain = screen.getByText('No Cover');
  await fireEvent(coverAgain, 'pressIn');
  await act(async () => {
    await new Promise<void>(resolve => setTimeout(resolve, 500));
  });
  await fireEvent(coverAgain, 'pressOut');
  await fireEvent.press(screen.getByText('fantasy'));
  expect(onTagPress).toHaveBeenCalledWith('genre:fantasy');
});

test('toggles favorite for a collection card', async () => {
  const collection = {
    tankoubon_id: 'c1',
    title: 'Fantasy Shelf',
    children: ['101', '102'],
    isfavorite: false,
  };
  await renderWithProviders(
    <ArchiveCard archive={collection as any} />,
  );

  await fireEvent(screen.getByText('No Cover'), 'pressIn');
  await act(async () => {
    await new Promise<void>(resolve => setTimeout(resolve, 500));
  });
  await fireEvent.press(
    await screen.findByRole('button', {name: 'Add favorite'}),
  );
  await waitFor(() =>
    expect(mockSetTankoubonFavorite).toHaveBeenCalledWith('c1', true),
  );
});
