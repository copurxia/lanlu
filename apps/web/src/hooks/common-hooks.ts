import { createMemo, createSignal, createTrackedEffect, onSettled, type Accessor } from 'solid-js';

export function useMounted(): boolean {
  return true;
}

export function useLocalStorage<T>(
  key: string,
  initialValue: T
): [Accessor<T>, (value: T | ((val: T) => T)) => void] {
  const readValue = (): T => {
    try {
      const item = window.localStorage.getItem(key);
      return item ? (JSON.parse(item) as T) : initialValue;
    } catch (error) {
      console.warn('Failed to read ' + key + ' from localStorage:', error);
      return initialValue;
    }
  };
  const [storedValue, setStoredValue] = createSignal<T>(() => readValue());

  const setValue = (value: T | ((val: T) => T)) => {
    try {
      const next = typeof value === 'function' ? (value as (val: T) => T)(storedValue()) : value;
      setStoredValue(() => next);
      window.localStorage.setItem(key, JSON.stringify(next));
    } catch (error) {
      console.warn('Failed to save ' + key + ' to localStorage:', error);
    }
  };

  return [storedValue, setValue] as const;
}

export function useDebounce<T>(value: Accessor<T>, delay: number): Accessor<T> {
  const [debouncedValue, setDebouncedValue] = createSignal<T>(() => value());
  createTrackedEffect(() => {
    const next = value();
    const handler = setTimeout(() => {
      setDebouncedValue(() => next);
    }, delay);
    return () => clearTimeout(handler);
  });
  return debouncedValue;
}

export function useToggle(initialValue: boolean = false): [Accessor<boolean>, () => void] {
  const [value, setValue] = createSignal(initialValue);
  const toggle = () => setValue((v) => !v);
  return [value, toggle] as const;
}

export function useAsync<T, E = string>(asyncFunction: () => Promise<T>, immediate: boolean = true) {
  const [status, setStatus] = createSignal<'idle' | 'pending' | 'success' | 'error'>('idle');
  const [data, setData] = createSignal<T | null>(null);
  const [error, setError] = createSignal<E | null>(null);

  const execute = async () => {
    setStatus('pending');
    setData(null);
    setError(null);
    try {
      const response = await asyncFunction();
      setData(() => response);
      setStatus('success');
      return response;
    } catch (err) {
      setError(() => err as E);
      setStatus('error');
      throw err;
    }
  };

  onSettled(() => {
    if (immediate) void execute();
  });

  return { execute, status, data, error };
}

export function useArray<T>(initialValue: T[] = []) {
  const [array, setArray] = createSignal<T[]>(initialValue);
  const add = (item: T) => setArray((prev) => [...prev, item]);
  const removeIndex = (index: number) => setArray((prev) => prev.filter((_, i) => i !== index));
  const remove = (item: T) => setArray((prev) => prev.filter((i) => i !== item));
  const clear = () => setArray([]);
  const update = (index: number, item: T) =>
    setArray((prev) => prev.map((i, iIndex) => (iIndex === index ? item : i)));
  return {
    get array() {
      return array();
    },
    add,
    remove,
    removeIndex,
    clear,
    update,
  };
}

export function useForm<T extends Record<string, unknown>>(initialValues: T) {
  const [values, setValues] = createSignal<T>(() => initialValues);
  const [errors, setErrors] = createSignal<Partial<Record<keyof T, string>>>(() => ({}));
  const [touched, setTouchedState] = createSignal<Partial<Record<keyof T, boolean>>>(() => ({}));

  const setValue = (name: keyof T, value: T[keyof T]) => {
    setValues((prev) => ({ ...prev, [name]: value }));
  };
  const setError = (name: keyof T, error: string) => {
    setErrors((prev) => ({ ...prev, [name]: error }));
  };
  const setTouched = (name: keyof T, isTouched: boolean = true) => {
    setTouchedState((prev) => ({ ...prev, [name]: isTouched }));
  };
  const reset = () => {
    setValues(() => initialValues as any);
    setErrors({});
    setTouchedState({});
  };
  const handleChange = (e: any) => {
    const { name, value } = e.target;
    if (!Object.prototype.hasOwnProperty.call(initialValues, name)) return;
    setValue(name as keyof T, value as T[keyof T]);
  };

  return {
    get values() {
      return values();
    },
    get errors() {
      return errors();
    },
    get touched() {
      return touched();
    },
    setValue,
    setError,
    setTouched,
    reset,
    handleChange,
  };
}

export function useWindowSize(): { width: number; height: number } {
  const [size, setSize] = createSignal({
    width: typeof window !== 'undefined' ? window.innerWidth : 0,
    height: typeof window !== 'undefined' ? window.innerHeight : 0,
  });
  onSettled(() => {
    const handleResize = () => setSize({ width: window.innerWidth, height: window.innerHeight });
    handleResize();
    window.addEventListener('resize', handleResize);
    return () => window.removeEventListener('resize', handleResize);
  });
  return {
    get width() {
      return size().width;
    },
    get height() {
      return size().height;
    },
  };
}

export function useBreakpoint(): Accessor<string> {
  const size = useWindowSize();
  return createMemo(() => {
    const width = size.width;
    if (width < 640) return 'sm';
    if (width < 768) return 'md';
    if (width < 1024) return 'lg';
    if (width < 1280) return 'xl';
    if (width < 1400) return '2xl';
    if (width < 1920) return '3xl';
    if (width < 2560) return '4xl';
    if (width < 3200) return '5xl';
    return '6xl';
  });
}

export function useGridColumnCount(): Accessor<number> {
  const size = useWindowSize();
  return createMemo(() => {
    const width = size.width;
    if (width < 640) return 2;
    if (width < 768) return 3;
    if (width < 1024) return 4;
    if (width < 1280) return 5;
    if (width < 1400) return 6;
    if (width < 1920) return 7;
    if (width < 2560) return 8;
    if (width < 3200) return 10;
    return 11;
  });
}

export function useDebounceCallback<T extends (...args: any[]) => any>(callback: T, delay: number): T {
  let timeout: ReturnType<typeof setTimeout> | null = null;
  onSettled(() => {
    return () => {
      if (timeout) clearTimeout(timeout);
    };
  });
  return ((...args: Parameters<T>) => {
    if (timeout) clearTimeout(timeout);
    timeout = setTimeout(() => callback(...args), delay);
  }) as T;
}
