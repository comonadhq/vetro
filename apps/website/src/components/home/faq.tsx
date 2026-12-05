import type { ReactNode } from "react";

import { Accordion, AccordionContent, AccordionItem, AccordionTrigger } from "@/components/ui/accordion";
import { site } from "@/lib/site";

const faqs: readonly { readonly q: string; readonly a: ReactNode }[] = [
  {
    q: "What do I install on the Mac?",
    a: `Vetro Host ${site.version}, the current public pre-release. Install it with: ${site.brewCommand}. Or download ${site.dmgName}. It requires macOS 26 or later and updates through Sparkle.`,
  },
  {
    q: "Where is the iPhone and iPad app?",
    a: (
      <>
        Published GitHub releases are Vetro Host disk images. The iPhone and iPad client is in the same repository.
        Official client builds use StoreKit 2. Building it is documented in the{" "}
        <a className="underline underline-offset-4" href={site.selfBuildUrl}>
          self-building guide
        </a>
        .
      </>
    ),
  },
  {
    q: "Which systems does it require?",
    a: "Vetro Host requires macOS 26 or later. The client requires iOS 26 or iPadOS 26 or later. Fold-aware layouts are enabled on iOS 27.1 and later.",
  },
  {
    q: "Do I open a port on my router?",
    a: "No. Local sessions stay on the network. Tailscale uses your mesh. Cloudflare Tunnel makes an outbound connection with cloudflared. The host does not open a port on your router.",
  },
  {
    q: "What does Cloudflare see?",
    a: "On a tunnel, Cloudflare terminates the outer TLS session. Vetro frames are already Noise ciphertext. The edge does not receive the display or the input in the clear. If you turn on Cloudflare Access, the host checks the Access token before the WebSocket upgrade.",
  },
  {
    q: "Can it unlock my Mac or see Secure Input?",
    a: "No. Vetro does not bypass the Lock Screen, Secure Input fields, or FileVault. Screen Recording and Accessibility are ordinary macOS permissions. Missing Accessibility permission forces view-only.",
  },
  {
    q: "Is there a browser client?",
    a: "Not in this beta. You control the Mac from the iPhone and iPad client.",
  },
  {
    q: "What does Personal cost?",
    a: "The client fallback prices are $24.99 per year or $49.99 once. Personal covers unlimited Macs, Device Groups, Tailscale, and a Cloudflare Tunnel you run. The Mac host stays free. A Comonad-hosted relay is specified for later and is not in this beta.",
  },
  {
    q: "How do I report a security issue?",
    a: `Email ${site.securityEmail} or open a private GitHub Security Advisory. Include steps, the version, and the impact. Do not file a public issue for a vulnerability.`,
  },
];

export function Faq() {
  return (
    <section className="border-t border-border" id="faq">
      <div className="mx-auto grid max-w-6xl md:grid-cols-[0.7fr_1.3fr]">
        <div className="px-4 py-16 md:px-6 md:py-20">
          <p className="font-mono text-xs text-muted-foreground">06</p>
          <h2 className="mt-3 text-3xl tracking-tight md:text-4xl">FAQ</h2>
        </div>
        <div className="border-t border-border px-4 md:border-t-0 md:border-l md:px-6">
          <Accordion collapsible type="single">
            {faqs.map((item) => (
              <AccordionItem key={item.q} value={item.q}>
                <AccordionTrigger>{item.q}</AccordionTrigger>
                <AccordionContent>{item.a}</AccordionContent>
              </AccordionItem>
            ))}
          </Accordion>
        </div>
      </div>
    </section>
  );
}
