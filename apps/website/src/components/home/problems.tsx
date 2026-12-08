import { Hand, Monitor, Route, ShieldCheck } from "lucide-react";

import { RichText } from "@/components/rich-text";
import { problems, problemsHeading, problemsLead, type ProblemCard } from "@/lib/page-copy";

function ProblemIcon({ icon }: { readonly icon: ProblemCard["icon"] }) {
  const className = "size-5";
  switch (icon) {
    case "route":
      return <Route aria-hidden className={className} />;
    case "shield":
      return <ShieldCheck aria-hidden className={className} />;
    case "hand":
      return <Hand aria-hidden className={className} />;
    case "monitor":
      return <Monitor aria-hidden className={className} />;
    default: {
      const exhaustive: never = icon;
      return exhaustive;
    }
  }
}

export function Problems() {
  return (
    <section className="border-b border-border" id="problems">
      <div className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-24">
        <div className="max-w-2xl">
          <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">Why Vetro</p>
          <h2 className="mt-3 text-3xl leading-[1.08] font-semibold tracking-tight text-balance sm:text-5xl">
            {problemsHeading}
          </h2>
          <p className="mt-3 text-base leading-7 text-muted-foreground sm:text-lg">{problemsLead}</p>
        </div>

        <ul className="mt-10 grid gap-4 md:grid-cols-2">
          {problems.map((item) => (
            <li
              className="flex flex-col justify-between rounded-3xl border border-border bg-surface p-6 sm:p-8"
              key={item.id}
            >
              <div>
                <div className="inline-flex size-10 items-center justify-center rounded-xl border border-border bg-surface-elevated text-foreground">
                  <ProblemIcon icon={item.icon} />
                </div>
                <p className="mt-4 text-sm leading-6 text-muted-foreground">{item.pain}</p>
                <h3 className="mt-2 text-xl leading-snug font-semibold tracking-tight text-balance sm:text-2xl">
                  {item.solution}
                </h3>
              </div>
              <p className="mt-3 text-sm leading-6 text-muted-foreground sm:text-base sm:leading-7">
                <RichText runs={item.body} />
              </p>
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}
