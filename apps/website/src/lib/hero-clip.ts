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
  "An iPhone opens Studio Mac from its list of Macs. One finger on the trackpad moves the Mac pointer, and a Mac keyboard adds a line to a list. Studio Mac asks to run a command, with the buttons Approve and Deny. A Home Screen widget shows the free space of the Mac and opens Free Up Space.";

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
