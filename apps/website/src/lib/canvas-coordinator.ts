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

export type CanvasCoordinator = {
  reportVisibility(id: string, ratio: number): void;
  remove(id: string): void;
  activeId(): string | null;
  subscribe(listener: () => void): () => void;
};

export function createCanvasCoordinator(): CanvasCoordinator {
  const ratios = new Map<string, number>();
  const listeners = new Set<() => void>();
  let currentActive: string | null = null;

  function recompute(): void {
    let bestId: string | null = null;
    let bestRatio = 0;
    for (const [id, ratio] of ratios) {
      if (ratio > bestRatio) {
        bestRatio = ratio;
        bestId = id;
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
    reportVisibility(id, ratio) {
      const normalized = Number.isFinite(ratio) && ratio > 0 ? ratio : 0;
      if (normalized === 0) {
        ratios.delete(id);
      } else {
        ratios.set(id, normalized);
      }
      recompute();
    },
    remove(id) {
      if (ratios.delete(id)) {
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
