import React from 'react';
import {fireEvent, screen} from '@testing-library/react-native';

import {Sidebar} from '../../src/components/Sidebar';
import {renderWithProviders} from '../../testing/renderWithProviders';

const categories = [
  {id: 1, catid: 'cat-1', name: 'Manga', enabled: true},
  {id: 2, catid: 'cat-2', name: 'Hidden', enabled: false},
  {id: 3, catid: 'cat-3', name: 'Movies', enabled: true},
];

const smartFilters = [
  {id: 7, name: 'Unread', query: 'unread$'},
];

test('selects categories, runs header actions and toggles theme/language', async () => {
  const onClose = jest.fn();
  const onSelectCategory = jest.fn();
  const onSwitchServer = jest.fn();
  const onSignOut = jest.fn();
  await renderWithProviders(
    <Sidebar
      open
      onClose={onClose}
      categories={categories as any}
      smartFilters={smartFilters as any}
      selectedCategoryId={null}
      onSelectCategory={onSelectCategory}
      serverName="Home NAS"
      onSwitchServer={onSwitchServer}
      onSignOut={onSignOut}
    />,
  );

  expect(screen.getByText('Home NAS')).toBeOnTheScreen();
  expect(screen.getByText('Categories')).toBeOnTheScreen();
  expect(screen.getByText('Smart Filters (1)')).toBeOnTheScreen();
  expect(screen.queryByText('Hidden')).toBeNull();

  await fireEvent.press(screen.getByText('Manga'));
  expect(onSelectCategory).toHaveBeenCalledWith(categories[0]);
  expect(onClose).toHaveBeenCalled();

  await fireEvent.press(screen.getByText('All'));
  expect(onSelectCategory).toHaveBeenCalledWith(null);

  await fireEvent.press(screen.getByText('Unread'));
  expect(onClose).toHaveBeenCalledTimes(3);

  await fireEvent.press(screen.getByRole('button', {name: 'Switch server'}));
  expect(onSwitchServer).toHaveBeenCalled();
  expect(onClose).toHaveBeenCalledTimes(4);
  await fireEvent.press(screen.getByRole('button', {name: 'Log out'}));
  expect(onSignOut).toHaveBeenCalled();
  expect(onClose).toHaveBeenCalledTimes(5);

  expect(screen.getByText('Light')).toBeOnTheScreen();
  await fireEvent.press(screen.getByText('Light'));
  expect(screen.getByText('Dark')).toBeOnTheScreen();
  await fireEvent.press(screen.getByText('Dark'));
  expect(screen.getAllByText('Follow system')).toHaveLength(1);

  expect(screen.getByText('English')).toBeOnTheScreen();
  await fireEvent.press(screen.getByText('English'));
  expect(screen.queryByText('English')).toBeNull();
  expect(screen.getAllByText('Follow system')).toHaveLength(2);
});
