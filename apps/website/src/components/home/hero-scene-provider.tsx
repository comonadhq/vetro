"use client";

import { createContext, useContext, useEffect, useState, useSyncExternalStore, type ReactNode } from "react";

import type { HeroPostureKey } from "@/lib/optics/hero-particles";

export const HERO_MOTION_PAUSED_STORAGE_KEY = "vetro-hero-motion-paused";

export type HeroLivePose = {
  fold: number;
  yaw: number;
  pitch: number;
  roll: number;
  posture: HeroPostureKey;
  foldVelocity: number;
  yawVelocity: number;
  timestamp: number;
};

export type HeroSceneWakeReason = "pose" | "preset" | "mode" | "pause";

export type HeroSceneController = {
  readonly pose: HeroLivePose;
  readonly getStageMode: () => "duo" | "tour";
  readonly getPaused: () => boolean;
  readonly hydratePaused: () => void;
  readonly publishPose: (sample: {
    readonly fold: number;
    readonly yaw: number;
    readonly pitch: number;
    readonly roll: number;
    readonly posture: HeroPostureKey;
    readonly now?: number;
  }) => void;
  readonly publishPreset: (posture: HeroPostureKey) => void;
  readonly setStageMode: (mode: "duo" | "tour") => void;
  readonly togglePaused: () => void;
  readonly subscribeWake: (listener: (reason: HeroSceneWakeReason) => void) => () => void;
  readonly subscribePaused: (listener: () => void) => () => void;
};

function finiteOr(value: number, fallback: number): number {
  return Number.isFinite(value) ? value : fallback;
}

function clamp(v: number, lo: number, hi: number): number {
  return Math.min(hi, Math.max(lo, v));
}

function readPersistedPaused(): boolean {
  try {
    if (typeof window === "undefined" || typeof window.localStorage === "undefined") {
      return false;
    }
    return window.localStorage.getItem(HERO_MOTION_PAUSED_STORAGE_KEY) === "1";
  } catch {
    return false;
  }
}

function writePersistedPaused(value: boolean): void {
  try {
    if (typeof window === "undefined" || typeof window.localStorage === "undefined") {
      return;
    }
    if (value) {
      window.localStorage.setItem(HERO_MOTION_PAUSED_STORAGE_KEY, "1");
    } else {
      window.localStorage.removeItem(HERO_MOTION_PAUSED_STORAGE_KEY);
    }
  } catch {
    // Ignore storage quota or private browsing restrictions.
  }
}

export function createHeroSceneController(): HeroSceneController {
  const pose: HeroLivePose = {
    fold: 0,
    yaw: -18,
    pitch: 7,
    roll: 0,
    posture: "closed",
    foldVelocity: 0,
    yawVelocity: 0,
    timestamp: 0,
  };

  let stageMode: "duo" | "tour" = "duo";
  let paused = false;

  const wakeListeners = new Set<(reason: HeroSceneWakeReason) => void>();
  const pauseListeners = new Set<() => void>();

  const emitWake = (reason: HeroSceneWakeReason) => {
    for (const listener of wakeListeners) {
      listener(reason);
    }
  };

  const emitPaused = () => {
    for (const listener of pauseListeners) {
      listener();
    }
  };

  return {
    pose,
    getStageMode: () => stageMode,
    getPaused: () => paused,
    hydratePaused() {
      const persisted = readPersistedPaused();
      if (persisted !== paused) {
        paused = persisted;
        emitPaused();
        emitWake("pause");
      }
    },
    publishPose(sample) {
      const now = sample.now ?? (typeof performance !== "undefined" ? performance.now() : 0);
      const nextFold = clamp(finiteOr(sample.fold, pose.fold), 0, 180);
      const nextYaw = finiteOr(sample.yaw, pose.yaw);
      const nextPitch = clamp(finiteOr(sample.pitch, pose.pitch), -85, 85);
      const nextRoll = finiteOr(sample.roll, pose.roll);

      const dtSec = pose.timestamp > 0 ? Math.max(0.004, Math.min(0.2, (now - pose.timestamp) / 1000)) : 0;
      const changed =
        Math.abs(nextFold - pose.fold) > 0.05 ||
        Math.abs(nextYaw - pose.yaw) > 0.05 ||
        Math.abs(nextPitch - pose.pitch) > 0.05 ||
        Math.abs(nextRoll - pose.roll) > 0.05 ||
        sample.posture !== pose.posture;

      if (dtSec > 0 && changed) {
        pose.foldVelocity = clamp((nextFold - pose.fold) / dtSec, -480, 480);
        pose.yawVelocity = clamp((nextYaw - pose.yaw) / dtSec, -480, 480);
      } else if (!changed) {
        pose.foldVelocity = 0;
        pose.yawVelocity = 0;
      }

      pose.fold = nextFold;
      pose.yaw = nextYaw;
      pose.pitch = nextPitch;
      pose.roll = nextRoll;
      pose.posture = sample.posture;
      pose.timestamp = now;

      if (changed) {
        emitWake("pose");
      }
    },
    publishPreset(posture) {
      pose.posture = posture;
      emitWake("preset");
    },
    setStageMode(mode) {
      if (stageMode === mode) {
        return;
      }
      stageMode = mode;
      pose.foldVelocity = 0;
      pose.yawVelocity = 0;
      emitWake("mode");
    },
    togglePaused() {
      paused = !paused;
      writePersistedPaused(paused);
      emitPaused();
      emitWake("pause");
    },
    subscribeWake(listener) {
      wakeListeners.add(listener);
      return () => {
        wakeListeners.delete(listener);
      };
    },
    subscribePaused(listener) {
      pauseListeners.add(listener);
      return () => {
        pauseListeners.delete(listener);
      };
    },
  };
}

const fallbackController = createHeroSceneController();
const HeroSceneContext = createContext<HeroSceneController>(fallbackController);

export function HeroSceneProvider({ children }: { readonly children: ReactNode }) {
  const [controller] = useState(createHeroSceneController);

  useEffect(() => {
    controller.hydratePaused();
  }, [controller]);

  return <HeroSceneContext.Provider value={controller}>{children}</HeroSceneContext.Provider>;
}

export function useHeroSceneController(): HeroSceneController {
  return useContext(HeroSceneContext);
}

export function useHeroMotionPaused(): boolean {
  const controller = useHeroSceneController();
  return useSyncExternalStore(controller.subscribePaused, controller.getPaused, () => false);
}
