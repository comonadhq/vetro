import { RichText } from "@/components/rich-text";
import { codeHeading, codeLead, codePoints } from "@/lib/page-copy";

export function CodeSection() {
  return (
    <section className="border-b border-border" id="code">
      <div className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-24">
        <div className="max-w-3xl">
          <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">Source</p>
          <h2 className="mt-3 text-3xl leading-[1.08] font-semibold tracking-tight text-balance sm:text-5xl">
            {codeHeading}
          </h2>
          <p className="mt-4 text-base leading-7 text-muted-foreground sm:text-lg sm:leading-8">
            <RichText runs={codeLead} />
          </p>
        </div>
        <ul className="mt-10 grid gap-4 md:grid-cols-2">
          {codePoints.map((point) => (
            <li className="rounded-3xl border border-border bg-surface p-6 sm:p-8" key={point.title}>
              <h3 className="text-xl leading-snug font-semibold tracking-tight text-balance">{point.title}</h3>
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
