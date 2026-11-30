import { useEffect, useRef, useState } from "react";

// charts are drawn in real pixels, so they need to know how wide they are
export function useWidth<T extends HTMLElement>() {
  const ref = useRef<T>(null);
  // no measurement yet: start from the window, not from a guess that can widen the layout viewport on a phone
  const [width, setWidth] = useState(() =>
    typeof window === "undefined" ? 900 : Math.max(300, Math.min(1180, window.innerWidth - 32)),
  );
  useEffect(() => {
    const watch = new ResizeObserver(([e]) => setWidth(Math.max(300, Math.floor(e.contentRect.width))));
    watch.observe(ref.current!);
    return () => watch.disconnect();
  }, []);
  return [ref, width] as const;
}
