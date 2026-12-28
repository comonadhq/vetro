import { RichText } from "@/components/rich-text";
import { codeHeading, codeLead, codePoints } from "@/lib/page-copy";

export function CodeSection() {
  return (
    <section className="border-b border-border bg-surface-elevated py-20 md:py-36" id="code">
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <div className="max-w-2xl">
          <p className="font-mono text-xs font-medium text-action">MIT open source</p>
          <h2 className="mt-3 font-display text-[clamp(2.25rem,5vw,4.5rem)] leading-[0.94] font-semibold tracking-[-0.045em] text-balance">
            {codeHeading}
          </h2>
          <p className="mt-4 max-w-[62ch] text-[17px] leading-7 text-muted-foreground">
            <RichText runs={codeLead} />
          </p>
        </div>
        <ul className="mt-12 grid gap-px overflow-hidden rounded-[20px] border border-border bg-border md:grid-cols-2">
          {codePoints.map((point) => (
            <li className="bg-background p-6 sm:p-8" key={point.title}>
              <h3 className="text-xl leading-snug font-semibold tracking-[-0.02em] text-balance">{point.title}</h3>
              <p className="mt-3 text-sm leading-6 text-muted-foreground sm:text-base sm:leading-7">
                <RichText runs={point.body} />
              </p>
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}
