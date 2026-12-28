import { RichText } from "@/components/rich-text";
import { codeHeading, codeLead, codePoints } from "@/lib/page-copy";

export function CodeSection() {
  return (
    <section className="border-b border-border bg-background py-16 md:py-24" id="code">
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <div className="max-w-2xl">
          <p className="font-mono text-xs font-medium text-action">MIT open source</p>
          <h2 className="mt-2.5 font-display text-[clamp(2rem,4.5vw,3.75rem)] leading-[0.98] font-semibold tracking-[-0.04em] text-balance">
            {codeHeading}
          </h2>
          <p className="mt-3 max-w-[58ch] text-base leading-7 text-muted-foreground sm:text-[17px]">
            <RichText runs={codeLead} />
          </p>
        </div>
        <ul className="mt-10 grid gap-px overflow-hidden rounded-[20px] border border-border bg-border md:grid-cols-2">
          {codePoints.map((point) => (
            <li className="bg-surface-elevated p-6 sm:p-7" key={point.title}>
              <h3 className="text-xl leading-snug font-semibold tracking-[-0.02em] text-balance">{point.title}</h3>
              <p className="mt-2.5 text-sm leading-6 text-muted-foreground sm:text-base sm:leading-7">
                <RichText runs={point.body} />
              </p>
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}
