import { ChevronRight, Globe, Laptop, QrCode } from "lucide-react";
import Link from "next/link";

import { GuideFigure } from "@/components/guide-figure";
import { RichParagraphs } from "@/components/rich-text";
import { guideScreens } from "@/lib/guide-screens";
import { steps, stepsAccentHeading, stepsHeading, stepsIntro, type Step } from "@/lib/page-copy";
import { cn } from "@/lib/utils";

const accentStyles = {
  blue: {
    icon: "text-blue-600 dark:text-blue-400",
    emphasis: "text-blue-600 dark:text-blue-400",
    link: "text-blue-600 hover:text-blue-700 dark:text-blue-400 dark:hover:text-blue-300",
  },
  amber: {
    icon: "text-amber-800 dark:text-amber-300",
    emphasis: "text-amber-800 dark:text-amber-300",
    link: "text-amber-800 hover:text-amber-950 dark:text-amber-300 dark:hover:text-amber-200",
  },
  teal: {
    icon: "text-teal-800 dark:text-teal-300",
    emphasis: "text-teal-800 dark:text-teal-300",
    link: "text-teal-800 hover:text-teal-950 dark:text-teal-300 dark:hover:text-teal-200",
  },
} as const satisfies Record<Step["accent"], { readonly icon: string; readonly emphasis: string; readonly link: string }>;

const setupScreens = {
  blue: guideScreens.permissions,
  amber: guideScreens.pairing,
  teal: guideScreens.remoteSignIn,
} as const;

function StepIcon({ accent }: { readonly accent: Step["accent"] }) {
  const className = cn("size-9", accentStyles[accent].icon);
  switch (accent) {
    case "blue":
      return <Laptop aria-hidden className={className} strokeWidth={1.6} />;
    case "amber":
      return <QrCode aria-hidden className={className} strokeWidth={1.6} />;
    case "teal":
      return <Globe aria-hidden className={className} strokeWidth={1.6} />;
    default: {
      const exhaustive: never = accent;
      return exhaustive;
    }
  }
}

export function Steps() {
  return (
    <section className="border-b border-border bg-surface py-20 md:py-28" id="how-it-works">
      <div className="mx-auto max-w-6xl px-4 md:px-6">
        <div className="max-w-3xl">
          <h2 className="text-3xl leading-[1.08] font-semibold tracking-tight text-balance sm:text-5xl">
            {stepsHeading}
          </h2>
          <p className="mt-2 text-3xl leading-[1.08] font-medium tracking-tight text-balance text-muted-foreground sm:text-5xl">
            {stepsAccentHeading}
          </p>
          <p className="mt-4 max-w-2xl text-base leading-7 text-muted-foreground sm:text-lg">{stepsIntro}</p>
        </div>

        <ol className="mt-12 grid gap-5 lg:grid-cols-3">
          {steps.map((step, index) => {
            const colors = accentStyles[step.accent];
            return (
              <li
                className="flex flex-col justify-between rounded-3xl border border-border bg-surface-elevated p-7 sm:p-8"
                key={step.emphasis}
              >
                <div>
                  <div className="flex items-center justify-between">
                    <StepIcon accent={step.accent} />
                    <span className="font-mono text-xs text-muted-foreground">0{index + 1}</span>
                  </div>
                  <h3 className="mt-6 text-xl leading-snug font-semibold tracking-tight text-balance sm:text-2xl">
                    <span className="sr-only">Step {index + 1}: </span>
                    {step.title}
                    <em className={cn("not-italic", colors.emphasis)}>{step.emphasis}</em>.
                  </h3>
                  <div className="mt-4">
                    <RichParagraphs
                      className="text-sm leading-6 text-muted-foreground sm:text-base sm:leading-7"
                      paragraphs={step.paragraphs}
                    />
                  </div>
                </div>
                <div className="mt-6 space-y-4">
                  <div className={step.accent === "teal" ? "lg:max-w-44" : undefined}>
                    <GuideFigure
                      screen={setupScreens[step.accent]}
                      sizes={step.accent === "teal" ? "(min-width: 1024px) 176px, 80vw" : "(min-width: 1024px) 300px, 80vw"}
                    />
                  </div>
                  <Link
                    className={cn("inline-flex items-center gap-1 text-sm font-medium hover:underline", colors.link)}
                    href={step.guideHref}
                  >
                    {step.guideLabel}
                    <ChevronRight aria-hidden className="size-4" />
                  </Link>
                </div>
              </li>
            );
          })}
        </ol>
      </div>
    </section>
  );
}
