import { RichText } from "@/components/rich-text";
import { formatUpdated } from "@/lib/guides";
import { socialMetadata } from "@/lib/metadata";
import { termsOfUse } from "@/lib/terms-of-use";

export const metadata = socialMetadata({
  title: termsOfUse.documentTitle,
  description: termsOfUse.description,
  path: termsOfUse.path,
});

export default function TermsOfUsePage() {
  return (
    <main className="mx-auto max-w-4xl px-4 py-16 md:px-6 md:py-20" id="content">
      <h1 className="text-4xl tracking-tight text-balance">{termsOfUse.title}</h1>
      <p className="mt-3 text-sm text-muted-foreground">Last updated: {formatUpdated(termsOfUse.updated)}</p>
      <div className="mt-10 space-y-10">
        {termsOfUse.sections.map((section) => (
          <section aria-labelledby={`${section.id}-heading`} className="border-t border-border pt-8" id={section.id} key={section.id}>
            <h2 className="text-2xl tracking-tight" id={`${section.id}-heading`}>
              {section.heading}
            </h2>
            <div className="mt-4 space-y-4">
              {section.paragraphs.map((runs, index) => (
                <p className="text-base leading-7 text-muted-foreground" key={index}>
                  <RichText runs={runs} />
                </p>
              ))}
            </div>
          </section>
        ))}
      </div>
    </main>
  );
}
