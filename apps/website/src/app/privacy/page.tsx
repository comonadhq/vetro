import Link from "next/link";

import { RichText } from "@/components/rich-text";
import { formatUpdated } from "@/lib/guides";
import { socialMetadata } from "@/lib/metadata";
import { privacyPolicy } from "@/lib/privacy-policy";

export const metadata = socialMetadata({
  title: privacyPolicy.documentTitle,
  description: privacyPolicy.description,
  path: privacyPolicy.path,
});

export default function PrivacyPolicyPage() {
  return (
    <main className="mx-auto max-w-4xl px-4 py-16 md:px-6 md:py-20" id="content">
      <p className="font-mono text-xs text-muted-foreground">
        <Link className="underline underline-offset-4" href="/">
          Vetro
        </Link>
      </p>
      <h1 className="mt-3 text-4xl tracking-tight text-balance">{privacyPolicy.title}</h1>
      <p className="mt-3 text-sm text-muted-foreground">Updated {formatUpdated(privacyPolicy.updated)}</p>
      <p className="mt-6 text-base leading-7">{privacyPolicy.lead}</p>
      <div className="mt-10 space-y-10">
        {privacyPolicy.sections.map((section) => (
          <section aria-labelledby={section.id} className="border-t border-border pt-8" key={section.id}>
            <h2 className="text-2xl tracking-tight" id={section.id}>
              {section.heading}
            </h2>
            <div className="mt-4 space-y-4">
              {section.paragraphs.map((runs, index) => (
                <p className="text-base leading-7 text-muted-foreground" key={index}>
                  <RichText runs={runs} />
                </p>
              ))}
            </div>
            {section.bullets ? (
              <ul className="mt-4 list-disc space-y-3 pl-6 text-base leading-7 text-muted-foreground">
                {section.bullets.map((runs, index) => (
                  <li key={index}>
                    <RichText runs={runs} />
                  </li>
                ))}
              </ul>
            ) : null}
          </section>
        ))}
      </div>
    </main>
  );
}
