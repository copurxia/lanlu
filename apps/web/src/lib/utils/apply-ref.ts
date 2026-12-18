export function applyRef(ref: any, value: any) {
  if (typeof ref === 'function') {
    ref(value);
  } else if (Array.isArray(ref)) {
    ref.forEach((item) => applyRef(item, value));
  } else if (ref && typeof ref === 'object') {
    ref.current = value;
  }
}
