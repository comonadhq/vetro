"use client";

import type { MouseEvent, ReactNode } from "react";

// The browser follows the link itself when the click never reaches the handler of next/link.
function leaveTheLinkToTheBrowser(event: MouseEvent<HTMLDivElement>) {
  if (event.target instanceof Element && event.target.closest("a")) {
    event.stopPropagation();
  }
}

/** Each link inside loads a new document, so no later script shares a history with this page. */
export function FullPageLinks({ children }: { readonly children: ReactNode }) {
  return <div onClickCapture={leaveTheLinkToTheBrowser}>{children}</div>;
}
