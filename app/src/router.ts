// real paths. plain links work: clicks on same-site links are caught here instead of reloading the page
import { useEffect, useState } from "react";

const moved = () => dispatchEvent(new Event("canary:moved"));

export function go(to: string) {
  history.pushState(null, "", to);
  moved();
  window.scrollTo(0, 0);
}

export function usePath() {
  const [path, setPath] = useState(location.pathname);
  useEffect(() => {
    const read = () => setPath(location.pathname);
    const click = (e: MouseEvent) => {
      if (e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
      const a = (e.target as Element).closest?.("a");
      if (!a || a.target || a.origin !== location.origin) return;
      e.preventDefault();
      go(a.pathname + a.search);
    };
    addEventListener("popstate", read);
    addEventListener("canary:moved", read);
    document.addEventListener("click", click);
    return () => {
      removeEventListener("popstate", read);
      removeEventListener("canary:moved", read);
      document.removeEventListener("click", click);
    };
  }, []);
  return path;
}
