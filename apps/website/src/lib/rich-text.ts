export type Availability = "1.0" | "later";

export const availabilityLabels = {
  "1.0": "Coming in 1.0",
  later: "Later",
} as const satisfies Record<Availability, string>;

export type TextRun = {
  readonly text: string;
  readonly availability?: Availability;
  readonly href?: string;
  readonly code?: boolean;
};

export function text(value: string): TextRun {
  return { text: value };
}

export function coming(value: string): TextRun {
  return { text: value, availability: "1.0" };
}

export function later(value: string): TextRun {
  return { text: value, availability: "later" };
}

export function link(value: string, href: string): TextRun {
  return { text: value, href };
}

export function code(value: string): TextRun {
  return { text: value, code: true };
}

export function plainText(runs: readonly TextRun[]): string {
  return runs
    .map((run) => (run.availability ? `${availabilityLabels[run.availability]} ${run.text}` : run.text))
    .join("")
    .replaceAll(/\s+/g, " ")
    .trim();
}
