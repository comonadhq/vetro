export type UnfoldPosture =
  | "closed"
  | "landscape"
  | "landscape-ajar"
  | "portrait"
  | "portrait-ajar"
  | "laptop"
  | "tent";

export type UnfoldFinish = "star-white" | "night-sky";

export type UnfoldPose = {
  readonly fold?: number;
  readonly yaw?: number;
  readonly pitch?: number;
  readonly roll?: number;
  readonly lean?: number;
  readonly anchor?: number;
  readonly glow?: number;
};

export interface UnfoldDeviceElement extends HTMLElement {
  fold: number;
  yaw: number;
  pitch: number;
  roll: number;
  posture: UnfoldPosture;
  readonly state: {
    readonly fold: number;
    readonly yaw: number;
    readonly pitch: number;
    readonly roll: number;
    readonly posture: UnfoldPosture;
  };
  setPosture(
    name: UnfoldPosture,
    options?: { readonly duration?: number; readonly easing?: string; readonly delay?: number; readonly force?: boolean },
  ): Promise<boolean>;
  animateTo(
    target: UnfoldPose,
    options?: { readonly duration?: number; readonly easing?: string; readonly delay?: number; readonly force?: boolean },
  ): Promise<boolean>;
  setPose(values: UnfoldPose): void;
  stop(): void;
  open(options?: { readonly duration?: number }): Promise<boolean>;
  close(options?: { readonly duration?: number }): Promise<boolean>;
  toggle(options?: { readonly duration?: number }): Promise<boolean>;
}

declare module "react" {
  namespace JSX {
    interface IntrinsicElements {
      "unfold-device": React.DetailedHTMLProps<
        React.HTMLAttributes<UnfoldDeviceElement>,
        UnfoldDeviceElement
      > & {
        posture?: UnfoldPosture;
        finish?: UnfoldFinish;
        inner?: string;
        cover?: string;
        "inner-portrait"?: string;
        "cover-landscape"?: string;
        interactive?: boolean | "";
        "tap-action"?: "flip" | "fold" | "none";
        click?: "flip" | "fold" | "none";
        zoom?: string | number;
        shadow?: string;
        label?: string;
        logo?: string;
      };
    }
  }
}
