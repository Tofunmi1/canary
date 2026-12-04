// the header and footer the evidence and replay pages share with the landing page, so the site reads as one place
import type { ReactNode } from "react";
import "./landing.css";

export function SiteHeader(props: { title: string; children?: ReactNode }) {
  return (
    <header className="l-surface">
      <nav>
        <a className="l-mark" href="/">
          CANARY
        </a>
        <a href="/evidence">Evidence</a>
        <a href="/replay">Replay</a>
        <a className="l-button" href="/try">
          Try it
        </a>
      </nav>
      <h1>{props.title}</h1>
      {props.children}
    </header>
  );
}

export function SiteFooter() {
  return (
    <footer className="l-foot">
      <h2>See a strategy earn or lose its limit.</h2>
      <a className="l-button dark" href="/try">
        Try it
      </a>
      <p>This site runs a test chain inside your browser, with test money. Nothing to install.</p>
    </footer>
  );
}
