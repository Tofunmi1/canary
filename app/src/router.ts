// real paths. plain links work: clicks on same-site links are caught here instead of reloading the page
//
// the site can live under a folder (GitHub Pages serves a project at /canary/). BASE is that folder, "" at the root. the pages
// are written with plain "/try" style links, so on a folder build every such link gets the folder put in front of it, once, here
import { useEffect, useState } from "react";

export const BASE = import.meta.env.BASE_URL.replace(/\/$/, "");

// a path as the app writes it ("/try") to where the browser has it ("/canary/try")
export const withBase = (to: string) => (BASE && to.startsWith("/") && to !== BASE && !to.startsWith(BASE + "/") ? BASE + to : to);
// and back: what the app routes on
const appPath = (p: string) => (BASE && (p === BASE || p.startsWith(BASE + "/")) ? p.slice(BASE.length) || "/" : p);

const moved = () => dispatchEvent(new Event("canary:moved"));

export function go(to: string) {
  history.pushState(null, "", withBase(to));
  moved();
  window.scrollTo(0, 0);
}

// put the folder in front of every link the pages render. only on a folder build
function fixLinks(root: ParentNode) {
  root.querySelectorAll?.('a[href^="/"]').forEach((a) => {
    const h = a.getAttribute("href")!;
    const fixed = withBase(h);
    if (fixed !== h) a.setAttribute("href", fixed);
  });
}

export function usePath() {
  const [path, setPath] = useState(appPath(location.pathname));
  useEffect(() => {
    const read = () => setPath(appPath(location.pathname));
    const click = (e: MouseEvent) => {
      if (e.defaultPrevented || e.button !== 0 || e.metaKey || e.ctrlKey || e.shiftKey || e.altKey) return;
      const a = (e.target as Element).closest?.("a");
      if (!a || a.target || a.origin !== location.origin) return;
      e.preventDefault();
      go(a.pathname + a.search);
    };
    let seen: MutationObserver | undefined;
    if (BASE) {
      fixLinks(document);
      seen = new MutationObserver(() => fixLinks(document));
      seen.observe(document.body, { childList: true, subtree: true });
    }
    addEventListener("popstate", read);
    addEventListener("canary:moved", read);
    document.addEventListener("click", click);
    return () => {
      seen?.disconnect();
      removeEventListener("popstate", read);
      removeEventListener("canary:moved", read);
      document.removeEventListener("click", click);
    };
  }, []);
  return path;
}
