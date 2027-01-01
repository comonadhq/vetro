"use client";

import { useEffect } from "react";

/** Takes the query out of the address bar, so that no later script or page can read it there. */
export function CleanAddress() {
  useEffect(() => {
    window.history.replaceState(null, "", window.location.pathname);
  }, []);
  return null;
}
