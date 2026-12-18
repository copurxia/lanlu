import { afterAll, afterEach, beforeAll, describe, expect, it, vi } from 'vitest';
import { createSignal } from 'solid-js';
import { cleanup, render } from '@solidjs/testing-library';
import { fireEvent, screen } from '@testing-library/dom';

import { SourceSelectFilter } from './SourceSelectFilter';
import type { SourceFilter } from '@/lib/services/source-plugin-service';

const filter: SourceFilter = {
  key: 'category',
  label: '分类',
  type: 'select',
  options: [
    { label: '同人志: 选择', value: '' },
    { label: '同人志', value: 'doujinshi' },
  ],
};

describe('SourceSelectFilter', () => {
  beforeAll(() => {
    Element.prototype.hasPointerCapture = () => false;
    Element.prototype.releasePointerCapture = () => {};
    Element.prototype.setPointerCapture = () => {};
    Element.prototype.scrollIntoView = () => {};
  });

  afterAll(() => {
    Reflect.deleteProperty(Element.prototype, 'hasPointerCapture');
    Reflect.deleteProperty(Element.prototype, 'releasePointerCapture');
    Reflect.deleteProperty(Element.prototype, 'setPointerCapture');
    Reflect.deleteProperty(Element.prototype, 'scrollIntoView');
  });

  afterEach(() => {
    cleanup();
  });

  it('shows the plugin empty-option label while collapsed and maps selection back to an empty value', async () => {
    const onValueChange = vi.fn();
    const [value, setValue] = createSignal('');
    render(() => (
      <SourceSelectFilter filter={filter} value={value()} onValueChange={onValueChange} />
    ));

    const trigger = screen.getByRole('combobox');
    expect(trigger).toHaveTextContent('同人志: 选择');

    setValue('doujinshi');
    expect(trigger).toHaveTextContent('同人志');

    fireEvent.click(trigger);
    const emptyOption = await screen.findByRole('option', { name: '同人志: 选择' });
    fireEvent.click(emptyOption);

    expect(onValueChange).toHaveBeenCalledWith('');
  });
});
