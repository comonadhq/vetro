export const clipLooks = ["light", "dark"] as const;
export type ClipLook = (typeof clipLooks)[number];

export const clipShapes = ["wide", "narrow"] as const;
export type ClipShape = (typeof clipShapes)[number];

export const clipSizes = {
  wide: { width: 1280, height: 800 },
  narrow: { width: 720, height: 1080 },
} as const satisfies Record<ClipShape, { readonly width: number; readonly height: number }>;

export const wideClipQuery = "(min-width: 768px)";
export const narrowClipQuery = "(max-width: 767.98px)";
export const lessMotionQuery = "(prefers-reduced-motion: reduce)";

export const clipDescription =
  "Vetro on an iPhone shows two Macs. A tap opens Studio Mac, and one finger on the trackpad moves the Mac pointer. Split View then shows the Mac above and the keys below, and a new task appears in the Trip Plan window. At the end, only that window is on the screen.";

export const clipNote = "The clip shows an example Mac desktop.";

export function clipPoster(shape: ClipShape, look: ClipLook): string {
  return `/clips/clip-${shape}-${look}.webp`;
}

export function clipMovie(shape: ClipShape, look: ClipLook): string {
  return `/clips/clip-${shape}-${look}.mp4`;
}

export type ClipView = "none" | "part" | "most";

export const mostOfTheClip = 0.35;

export function clipView(isInView: boolean, share: number): ClipView {
  if (!isInView) {
    return "none";
  }
  return share >= mostOfTheClip ? "most" : "part";
}

export type ClipChoice = "none" | "play" | "pause";

export type ClipConditions = {
  readonly view: ClipView;
  readonly wantsLessMotion: boolean;
  readonly choice: ClipChoice;
};

export function clipPlays({ view, wantsLessMotion, choice }: ClipConditions): boolean {
  switch (choice) {
    case "none":
      return view === "most" && !wantsLessMotion;
    case "play":
      return view !== "none";
    case "pause":
      return false;
  }
}

export function clipStopped(error: unknown): boolean {
  return !(error instanceof DOMException && error.name === "AbortError");
}
