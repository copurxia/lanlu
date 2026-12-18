import { describe, expect, it, afterEach } from 'vitest';
import { activateFocusTrap, createFocusTrap, getFocusableElements, trapFocusTab } from './focus-trap';

function mount(html: string) {
  const root = document.createElement('div');
  root.innerHTML = html;
  document.body.appendChild(root);
  return root;
}

function keydown(key: string, opts: KeyboardEventInit = {}) {
  const event = new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true, ...opts });
  document.dispatchEvent(event);
  return event;
}

afterEach(() => {
  document.body.innerHTML = '';
});

describe('focus-trap', () => {
  it('collects only visible focusable elements', () => {
    const root = mount(`
      <div id="a">
        <button id="b1">one</button>
        <button id="b2" disabled>two</button>
        <button id="b3" hidden>three</button>
        <input id="i1" />
        <input id="i2" type="hidden" />
        <div id="d1" style="display: none"><button id="b4">four</button></div>
      </div>
    `);
    const ids = getFocusableElements(root.querySelector('#a') as HTMLElement).map((el) => el.id);
    expect(ids).toEqual(['b1', 'i1']);
  });

  it('wraps Tab and Shift+Tab inside the container', () => {
    const root = mount(`
      <div id="trap">
        <button id="first">first</button>
        <button id="last">last</button>
      </div>
    `);
    const trap = root.querySelector('#trap') as HTMLElement;
    const first = root.querySelector('#first') as HTMLElement;
    const last = root.querySelector('#last') as HTMLElement;

    last.focus();
    const forward = new KeyboardEvent('keydown', { key: 'Tab', bubbles: true, cancelable: true });
    trapFocusTab(trap, forward);
    expect(forward.defaultPrevented).toBe(true);
    expect(document.activeElement).toBe(first);

    first.focus();
    const backward = new KeyboardEvent('keydown', { key: 'Tab', shiftKey: true, bubbles: true, cancelable: true });
    trapFocusTab(trap, backward);
    expect(backward.defaultPrevented).toBe(true);
    expect(document.activeElement).toBe(last);
  });

  it('focuses container when it has no focusable children', () => {
    const root = mount('<div id="empty"></div>');
    const empty = root.querySelector('#empty') as HTMLElement;
    const event = new KeyboardEvent('keydown', { key: 'Tab', bubbles: true, cancelable: true });
    trapFocusTab(empty, event);
    expect(event.defaultPrevented).toBe(true);
    expect(empty.getAttribute('tabindex')).toBe('-1');
    expect(document.activeElement).toBe(empty);
  });

  it('moves focus into the trap and restores it on release', () => {
    const root = mount(`
      <button id="outside">outside</button>
      <div id="overlay"><button id="inside">inside</button></div>
    `);
    const outside = root.querySelector('#outside') as HTMLElement;
    const overlay = root.querySelector('#overlay') as HTMLElement;
    outside.focus();

    const release = activateFocusTrap(overlay);
    expect(document.activeElement).toBe(root.querySelector('#inside'));

    keydown('Tab');
    expect(document.activeElement?.id).toBe('inside');

    release();
    expect(document.activeElement).toBe(outside);
  });

  it('createFocusTrap handles initial focus and removes listener on cleanup', () => {
    const root = mount('<div id="box"><button id="x">x</button></div>');
    const box = root.querySelector('#box') as HTMLElement;
    const release = createFocusTrap(box);
    expect(document.activeElement?.id).toBe('x');
    release();
    const event = new KeyboardEvent('keydown', { key: 'Tab', bubbles: true, cancelable: true });
    document.dispatchEvent(event);
    expect(event.defaultPrevented).toBe(false);
  });
});
