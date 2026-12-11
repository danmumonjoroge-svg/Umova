import { useEffect, useState } from 'react';
// Runs an async loader; returns { data, error, loading }. A failed call shows a plain message instead of a blank page.
export function useAsync(fn, deps) {
  const [s, set] = useState({ data: null, error: null, loading: true });
  useEffect(() => {
    let live = true;
    set((x) => ({ ...x, loading: true, error: null }));
    Promise.resolve().then(fn).then((data) => live && set({ data, error: null, loading: false }), (error) => live && set({ data: null, error, loading: false }));
    return () => { live = false; };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, deps);
  return s;
}
