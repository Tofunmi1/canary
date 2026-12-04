// our own dropdown, in place of the browser's. a button that shows the choice and a listbox under it. it works from the
// keyboard (arrows, Home, End, Enter, Escape, typing a letter) and takes its colours from where it sits, so it reads on the
// yellow surface and on the slate alike. options may carry a group name; a group's name is printed above its options
import { useEffect, useId, useMemo, useRef, useState } from "react";
import "./select.css";

export type Option<V extends string | number> = { value: V; label: string; group?: string };

type Props<V extends string | number> = {
  value: V;
  options: Option<V>[];
  onChange: (value: V) => void;
  disabled?: boolean;
  label?: string; // for screen readers when the visible label is somewhere else
  className?: string;
};

export function Select<V extends string | number>({ value, options, onChange, disabled, label, className }: Props<V>) {
  const id = useId();
  const root = useRef<HTMLSpanElement>(null);
  const list = useRef<HTMLUListElement>(null);
  const [open, setOpen] = useState(false);
  const [up, setUp] = useState(false);
  const current = Math.max(0, options.findIndex((o) => o.value === value));
  const [active, setActive] = useState(current);
  const typed = useRef({ text: "", at: 0 });

  // group headings go between options, in the order the options come
  const rows = useMemo(() => {
    const out: ({ kind: "group"; text: string } | { kind: "option"; at: number })[] = [];
    options.forEach((o, i) => {
      if (o.group && o.group !== options[i - 1]?.group) out.push({ kind: "group", text: o.group });
      out.push({ kind: "option", at: i });
    });
    return out;
  }, [options]);

  const show = () => {
    if (disabled) return;
    const r = root.current?.getBoundingClientRect();
    if (r) setUp(window.innerHeight - r.bottom < 280 && r.top > window.innerHeight - r.bottom);
    setActive(current);
    setOpen(true);
  };
  const choose = (i: number) => {
    setOpen(false);
    root.current?.querySelector("button")?.focus();
    if (options[i] && options[i].value !== value) onChange(options[i].value);
  };

  useEffect(() => {
    if (!open) return;
    const away = (e: PointerEvent) => {
      if (!root.current?.contains(e.target as Node)) setOpen(false);
    };
    document.addEventListener("pointerdown", away);
    return () => document.removeEventListener("pointerdown", away);
  }, [open]);

  useEffect(() => {
    if (open) list.current?.querySelector('[data-active="true"]')?.scrollIntoView({ block: "nearest" });
  }, [open, active]);

  const onKey = (e: React.KeyboardEvent) => {
    if (disabled) return;
    const last = options.length - 1;
    if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      e.preventDefault();
      if (!open) return show();
      setActive((a) => Math.min(last, Math.max(0, a + (e.key === "ArrowDown" ? 1 : -1))));
    } else if (e.key === "Home" || e.key === "End") {
      if (!open) return;
      e.preventDefault();
      setActive(e.key === "Home" ? 0 : last);
    } else if (e.key === "Enter" || e.key === " ") {
      e.preventDefault();
      if (open) choose(active);
      else show();
    } else if (e.key === "Escape" && open) {
      e.preventDefault();
      setOpen(false);
    } else if (e.key === "Tab" && open) {
      setOpen(false);
    } else if (e.key.length === 1 && !e.ctrlKey && !e.metaKey) {
      // type to jump: "ad" finds "Adaptive"
      const now = Date.now();
      typed.current = { text: (now - typed.current.at > 700 ? "" : typed.current.text) + e.key.toLowerCase(), at: now };
      const hit = options.findIndex((o) => o.label.toLowerCase().startsWith(typed.current.text));
      if (hit >= 0) {
        if (!open) show();
        setActive(hit);
      }
    }
  };

  return (
    <span ref={root} className={"sel" + (className ? " " + className : "")} onKeyDown={onKey}>
      <button
        type="button"
        className="sel-btn"
        aria-haspopup="listbox"
        aria-expanded={open}
        aria-controls={open ? id : undefined}
        aria-label={label}
        disabled={disabled}
        onClick={() => (open ? setOpen(false) : show())}
      >
        <span>{options[current]?.label}</span>
      </button>
      {open && (
        <ul ref={list} id={id} role="listbox" className={"sel-list" + (up ? " up" : "")} tabIndex={-1}>
          {rows.map((r, n) =>
            r.kind === "group" ? (
              <li key={"g" + n} role="presentation" className="sel-group">
                {r.text}
              </li>
            ) : (
              <li
                key={options[r.at].value}
                role="option"
                aria-selected={options[r.at].value === value}
                data-active={r.at === active}
                className="sel-opt"
                onPointerEnter={() => setActive(r.at)}
                onClick={() => choose(r.at)}
              >
                {options[r.at].label}
              </li>
            ),
          )}
        </ul>
      )}
    </span>
  );
}
