import { Accordion, AccordionContent, AccordionItem, AccordionTrigger } from "@/components/ui/accordion";
import { RichText } from "@/components/rich-text";
import { faqs } from "@/lib/faq";
import type { MacRelease } from "@/lib/mac-release";
import { releaseRuns } from "@/lib/release-copy";
import { site } from "@/lib/site";

export function Faq({ release }: { readonly release: MacRelease }) {
  return (
    <section className="border-b border-border py-16 md:py-24" id="faq">
      <div className="mx-auto max-w-3xl px-4 md:px-6">
        <div className="text-center">
          <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">FAQ</p>
          <h2 className="mt-3 text-3xl leading-[1.08] font-semibold tracking-tight sm:text-5xl">Questions</h2>
          <p className="mt-3 text-sm text-muted-foreground sm:text-base">
            Security or setup question?{" "}
            <a className="font-medium text-foreground underline underline-offset-4" href={`mailto:${site.securityEmail}`}>
              {site.securityEmail}
            </a>
          </p>
        </div>

        <div className="mt-10 border-t border-border">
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
    </section>
  );
}
