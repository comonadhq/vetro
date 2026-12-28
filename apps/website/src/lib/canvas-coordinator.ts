export type CanvasPlayPreference = {
  readonly epochSnapshot: number;
  readonly playing: boolean;
};

export function resolveCanvasPlayback(
  reducedMotion: boolean,
  osEpoch: number,
  preference: CanvasPlayPreference | null,
): boolean {
  if (preference !== null && preference.epochSnapshot === osEpoch) {
    return preference.playing;
  }
  return !reducedMotion;
}

export type CanvasVisibilityOptions = {
  readonly viewportShare?: number;
  readonly interactive?: boolean;
};

export function computeViewportShare(entry: IntersectionObserverEntry): number {
  if (!entry.isIntersecting) {
    return 0;
  }
  const viewportWidth = entry.rootBounds?.width ?? (typeof window !== "undefined" ? window.innerWidth : 1);
  const viewportHeight = entry.rootBounds?.height ?? (typeof window !== "undefined" ? window.innerHeight : 1);
  const viewportArea = Math.max(1, viewportWidth * viewportHeight);
  const visibleArea = Math.max(0, entry.intersectionRect.width * entry.intersectionRect.height);
  if (visibleArea === 0) {
    return entry.intersectionRatio;
  }
  return Math.min(1, visibleArea / viewportArea);
}

type VisibilityEntry = {
  readonly score: number;
  readonly interactive: boolean;
};

export type CanvasCoordinator = {
  reportVisibility(id: string, ratio: number, options?: CanvasVisibilityOptions): void;
  remove(id: string): void;
  activeId(): string | null;
  subscribe(listener: () => void): () => void;
};

export function createCanvasCoordinator(): CanvasCoordinator {
  const entries = new Map<string, VisibilityEntry>();
  const listeners = new Set<() => void>();
  let currentActive: string | null = null;

  function recompute(): void {
    let bestId: string | null = null;
    let bestInteractive = false;
    let bestScore = 0;

    for (const [id, entry] of entries) {
      const winsByInteraction = entry.interactive && !bestInteractive;
      const sameTierBetterScore = entry.interactive === bestInteractive && entry.score > bestScore;
      if (winsByInteraction || sameTierBetterScore) {
        bestId = id;
        bestInteractive = entry.interactive;
        bestScore = entry.score;
      }
    }

    if (bestId !== currentActive) {
      currentActive = bestId;
      for (const listener of listeners) {
        listener();
      }
    }
  }

  return {
    reportVisibility(id, ratio, options) {
      const rawScore = options?.viewportShare !== undefined ? options.viewportShare : ratio;
      const normalized = Number.isFinite(rawScore) && rawScore > 0 ? rawScore : 0;
      if (normalized === 0) {
        entries.delete(id);
      } else {
        entries.set(id, {
          score: normalized,
          interactive: Boolean(options?.interactive),
        });
      }
      recompute();
    },
    remove(id) {
      if (entries.delete(id)) {
        recompute();
      }
    },
    activeId() {
      return currentActive;
    },
    subscribe(listener) {
      listeners.add(listener);
      return () => {
        listeners.delete(listener);
      };
    },
  };
}

export const canvasCoordinator = createCanvasCoordinator();
