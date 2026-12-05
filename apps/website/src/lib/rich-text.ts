export type TextRun = {
  readonly text: string;
  readonly coming?: boolean;
  readonly href?: string;
  readonly code?: boolean;
};

export function text(value: string): TextRun {
  return { text: value };
}

export function coming(value: string): TextRun {
  return { text: value, coming: true };
}

export function link(value: string, href: string): TextRun {
  return { text: value, href };
}

export function code(value: string): TextRun {
  return { text: value, code: true };
}

export function plainText(runs: readonly TextRun[]): string {
  return runs
    .map((run) => (run.coming ? `Coming in 1.0 ${run.text}` : run.text))
    .join("")
    .replaceAll(/\s+/g, " ")
    .trim();
}
