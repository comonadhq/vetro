import { ChevronRight } from "lucide-react";
import Link from "next/link";

import { GuideFigure } from "@/components/guide-figure";
import { RichText } from "@/components/rich-text";
import { guideScreens } from "@/lib/guide-screens";
import type { MacRelease } from "@/lib/mac-release";
import { stepLinks, steps, stepsHeading, type Step } from "@/lib/page-copy";
import { releaseRuns } from "@/lib/release-copy";

const stepScreens = {
  permissions: guideScreens.permissions,
  pairing: guideScreens.pairing,
  remoteSignIn: guideScreens.remoteSignIn,
} as const satisfies Record<NonNullable<Step["screen"]>, (typeof guideScreens)[keyof typeof guideScreens]>;

export function Steps({ release }: { readonly release: MacRelease }) {
  return (
    <section className="border-b border-border bg-surface py-20 md:py-28" id="how-it-works">
      <div className="mx-auto max-w-6xl px-4 md:px-6">
        <h2 className="max-w-3xl text-3xl leading-[1.08] font-semibold tracking-tight text-balance sm:text-5xl">
          {stepsHeading}
        </h2>
        <ol className="mt-12 grid gap-5 md:grid-cols-2">
          {steps.map((step, index) => (
            <li className="flex flex-col rounded-3xl border border-border bg-surface-elevated p-7 sm:p-8" key={step.id}>
              <span className="font-mono text-xs text-muted-foreground">0{index + 1}</span>
              <p className="mt-4 text-base leading-7 text-foreground sm:text-lg">
                <span className="sr-only">Step {index + 1}. </span>
                <RichText runs={releaseRuns(step.runs, release)} />
              </p>
              {step.screen ? (
                <div className="mt-6">
                  <GuideFigure
                    screen={stepScreens[step.screen]}
                    sizes="(min-width: 768px) 480px, 80vw"
                  />
                </div>
              ) : null}
            </li>
          ))}
        </ol>
        <ul className="mt-8 flex flex-wrap gap-x-6 gap-y-3">
          {stepLinks.map((item) => (
            <li key={item.href}>
              <Link
                className="inline-flex items-center gap-1 text-sm font-medium text-foreground hover:underline"
                href={item.href}
              >
                {item.label}
                <ChevronRight aria-hidden className="size-4" />
              </Link>
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}
