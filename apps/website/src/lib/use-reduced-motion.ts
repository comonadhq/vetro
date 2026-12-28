"use client";

import { useSyncExternalStore } from "react";

const REDUCED_MOTION_QUERY = "(prefers-reduced-motion: reduce)";

export type ReducedMotionState = {
  readonly reduced: boolean;
  readonly epoch: number;
};

const SERVER_SNAPSHOT: ReducedMotionState = { reduced: true, epoch: 0 };

let currentState: ReducedMotionState | null = null;
let mediaQuery: MediaQueryList | null = null;
const listeners = new Set<() => void>();

function ensureMediaQuery(): MediaQueryList {
  if (!mediaQuery) {
    mediaQuery = window.matchMedia(REDUCED_MOTION_QUERY);
    currentState = { reduced: mediaQuery.matches, epoch: 0 };
    mediaQuery.addEventListener("change", (event) => {
      const prevEpoch = currentState?.epoch ?? 0;
      currentState = { reduced: event.matches, epoch: prevEpoch + 1 };
      for (const listener of listeners) {
        listener();
      }
    });
  }
  return mediaQuery;
}

function subscribe(onChange: () => void): () => void {
  ensureMediaQuery();
  listeners.add(onChange);
  return () => {
    listeners.delete(onChange);
  };
}

function getSnapshot(): ReducedMotionState {
  const media = ensureMediaQuery();
  if (!currentState) {
    currentState = { reduced: media.matches, epoch: 0 };
  }
  return currentState;
}

export function useReducedMotionState(): ReducedMotionState {
  return useSyncExternalStore(subscribe, getSnapshot, () => SERVER_SNAPSHOT);
}

export function useReducedMotion(): boolean {
  return useReducedMotionState().reduced;
}
