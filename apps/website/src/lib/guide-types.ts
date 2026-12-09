import type { GuideScreen } from "@/lib/guide-screens";
import { text, type TextRun } from "@/lib/rich-text";

export type GuideStep = { readonly runs: readonly TextRun[]; readonly screen?: GuideScreen };
type StepContent = readonly TextRun[] | GuideStep;

export type GuideBlock =
  | { readonly kind: "answer"; readonly runs: readonly TextRun[] }
  | { readonly kind: "prose"; readonly heading?: string; readonly runs: readonly TextRun[] }
  | { readonly kind: "steps"; readonly heading?: string; readonly items: readonly StepContent[] }
  | { readonly kind: "limits"; readonly runs: readonly TextRun[] }
  | { readonly kind: "next"; readonly links: readonly { readonly href: string; readonly label: string }[] };

export type Guide = {
  readonly slug: string;
  readonly title: string;
  readonly documentTitle: string;
  readonly description: string;
  readonly published?: string;
  readonly updated?: string;
  readonly blocks: readonly GuideBlock[];
};

export function illustratedStep(screen: GuideScreen, instruction: string): GuideStep {
  return { screen, runs: [text(instruction)] };
}

export function guideStep(item: StepContent): GuideStep {
  return "runs" in item ? item : { runs: item };
}
