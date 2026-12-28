import { Accordion, AccordionContent, AccordionItem, AccordionTrigger } from "@/components/ui/accordion";
import { RichText } from "@/components/rich-text";
import { faqs } from "@/lib/faq";
import type { MacRelease } from "@/lib/mac-release";
import { releaseRuns } from "@/lib/release-copy";
import { site } from "@/lib/site";

export function Faq({ release }: { readonly release: MacRelease }) {
  return (
    <section className="border-b border-border bg-surface-elevated py-16 md:py-24" id="faq">
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <div className="grid gap-10 lg:grid-cols-[0.75fr_1.25fr] lg:items-start">
          <div>
            <p className="font-mono text-xs font-medium text-action">FAQ</p>
            <h2 className="mt-2.5 font-display text-[clamp(2rem,4vw,3.25rem)] leading-[0.98] font-semibold tracking-[-0.04em]">
              Questions
            </h2>
            <p className="mt-3 max-w-sm text-sm leading-6 text-muted-foreground sm:text-base">
              Security or setup question? Email{" "}
              <a
                className="font-medium text-foreground underline underline-offset-4 hover:text-action"
                href={`mailto:${site.securityEmail}`}
              >
                {site.securityEmail}
              </a>
              .
            </p>
          </div>

          <div className="border-t border-border">
            <Accordion>
              {faqs.map((item) => (
                <AccordionItem key={item.question} value={item.question}>
                  <AccordionTrigger>{item.question}</AccordionTrigger>
                  <AccordionContent className="text-base leading-7">
                    <RichText runs={releaseRuns(item.answer, release)} />
                  </AccordionContent>
                </AccordionItem>
              ))}
            </Accordion>
          </div>
        </div>
      </div>
    </section>
  );
}
