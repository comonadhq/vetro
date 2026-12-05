import { Accordion, AccordionContent, AccordionItem, AccordionTrigger } from "@/components/ui/accordion";
import { RichText } from "@/components/rich-text";
import { faqs } from "@/lib/faq";

export function Faq() {
  return (
    <section className="border-b border-border" id="faq">
      <div className="mx-auto grid max-w-6xl md:grid-cols-[0.7fr_1.3fr]">
        <div className="px-4 py-16 md:px-6 md:py-20">
          <h2 className="text-3xl tracking-tight md:text-4xl">Questions</h2>
        </div>
        <div className="border-t border-border px-4 md:border-t-0 md:border-l md:px-6">
          <Accordion collapsible type="single">
            {faqs.map((item) => (
              <AccordionItem key={item.question} value={item.question}>
                <AccordionTrigger>{item.question}</AccordionTrigger>
                <AccordionContent className="text-base leading-7">
                  <RichText runs={item.answer} />
                </AccordionContent>
              </AccordionItem>
            ))}
          </Accordion>
        </div>
      </div>
    </section>
  );
}
