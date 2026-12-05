import { RichParagraphs } from "@/components/rich-text";
import { steps, stepsHeading, stepsIntro } from "@/lib/page-copy";

export function Steps() {
  return (
    <section className="border-b border-border" id="how-it-works">
      <div className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-20">
        <h2 className="max-w-3xl text-3xl tracking-tight md:text-4xl">{stepsHeading}</h2>
        <p className="mt-4 max-w-2xl text-base leading-7 text-muted-foreground">{stepsIntro}</p>
      </div>
      <ol className="mx-auto grid max-w-6xl border-t border-border md:grid-cols-3">
        {steps.map((step, index) => (
          <li
            className="border-b border-border px-4 py-10 last:border-b-0 md:border-r md:border-b-0 md:px-6 md:last:border-r-0"
            key={step.title}
          >
            <p className="font-mono text-xs text-muted-foreground">{index + 1}</p>
            <h3 className="mt-3 text-2xl tracking-tight">{step.title}</h3>
            <div className="mt-4">
              <RichParagraphs paragraphs={step.paragraphs} />
            </div>
          </li>
        ))}
      </ol>
    </section>
  );
}
