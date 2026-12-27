import React from 'react';
import {fireEvent, screen} from '@testing-library/react-native';

import {OptionSelectSheet} from '../../src/screens/reader/OptionSelectSheet';
import {renderWithProviders} from '../../testing/renderWithProviders';

const t = (key: string) => {
  if (key === 'common.close') return 'Close';
  return key;
};

function StatefulSheet({
  onSelect,
  onClose,
  multiSelect = false,
}: {
  onSelect?: (value: number) => void;
  onClose: () => void;
  multiSelect?: boolean;
}) {
  const [selectedValues, setSelectedValues] = React.useState<number[]>(
    multiSelect ? [0, 1] : [0],
  );
  const [open, setOpen] = React.useState(true);
  return (
    <OptionSelectSheet
      open={open}
      multiSelect={multiSelect}
      title={multiSelect ? 'Subtitle' : 'Switch Source'}
      options={
        multiSelect
          ? [
              {value: 0, label: 'Off'},
              {value: 1, label: 'External · English'},
            ]
          : [
              {value: 0, label: 'Source 1/2'},
              {value: 1, label: 'Source 2/2'},
            ]
      }
      selectedValues={selectedValues}
      onSelect={value => {
        onSelect?.(value);
        setSelectedValues(prev =>
          multiSelect
            ? prev.includes(value)
              ? prev.filter(item => item !== value)
              : [...prev, value]
            : [value],
        );
      }}
      onClose={() => {
        setOpen(false);
        onClose();
      }}
      t={t}
    />
  );
}

test('selects an option and closes from the sheet', async () => {
  const onSelect = jest.fn();
  const onClose = jest.fn();
  await renderWithProviders(
    <StatefulSheet onSelect={onSelect} onClose={onClose} />,
  );

  expect(screen.getByText('Switch Source')).toBeOnTheScreen();
  expect(screen.getByRole('button', {name: 'Source 1/2'})).toBeSelected();
  expect(screen.getByRole('button', {name: 'Source 2/2'})).not.toBeSelected();

  await fireEvent.press(screen.getByText('Source 2/2'));
  expect(onSelect).toHaveBeenCalledWith(1);
  expect(screen.getByRole('button', {name: 'Source 2/2'})).toBeSelected();
  expect(screen.getByRole('button', {name: 'Source 1/2'})).not.toBeSelected();

  await fireEvent.press(screen.getByText('Close'));
  expect(onClose).toHaveBeenCalled();
});

test('supports multi-select sheets and multiple active values', async () => {
  const onSelect = jest.fn();
  await renderWithProviders(
    <StatefulSheet multiSelect onSelect={onSelect} onClose={jest.fn()} />,
  );

  expect(screen.getByRole('button', {name: 'Off'})).toBeSelected();
  expect(
    screen.getByRole('button', {name: 'External · English'}),
  ).toBeSelected();

  await fireEvent.press(screen.getByText('Off'));
  expect(onSelect).toHaveBeenCalledWith(0);
  expect(screen.getByRole('button', {name: 'Off'})).not.toBeSelected();
  expect(
    screen.getByRole('button', {name: 'External · English'}),
  ).toBeSelected();
});
