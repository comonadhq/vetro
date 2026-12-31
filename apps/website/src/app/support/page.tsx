import { RichText } from "@/components/rich-text";
import { socialMetadata } from "@/lib/metadata";
import { site } from "@/lib/site";
import { support } from "@/lib/support";

export const metadata = socialMetadata({
  title: support.documentTitle,
  description: support.description,
  path: support.path,
});

export default function SupportPage() {
  return (
    <main className="mx-auto max-w-4xl px-4 py-16 md:px-6 md:py-20" id="content">
      <h1 className="text-4xl tracking-tight text-balance">{support.title}</h1>
      <p className="mt-6 text-base leading-7">
        <RichText runs={support.contact} />
      </p>
      <div className="mt-10 space-y-10">
        {support.answers.map(({ id, question, answer }) => (
          <section aria-labelledby={id} className="border-t border-border pt-8" key={id}>
            <h2 className="text-2xl tracking-tight" id={id}>
              {question}
            </h2>
            <p className="mt-4 text-base leading-7 text-muted-foreground">
              <RichText runs={answer} />
            </p>
          </section>
        ))}
      </div>
      <p className="mt-10 border-t border-border pt-8 text-sm leading-6 text-muted-foreground">
        Vetro is made by{" "}
        <a className="underline underline-offset-4 hover:text-foreground" href={site.comonadUrl}>
          Comonad Limited
        </a>
        .
      </p>
    </main>
  );
}
