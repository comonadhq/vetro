import type { ReactNode } from "react";

import { Accordion, AccordionContent, AccordionItem, AccordionTrigger } from "@/components/ui/accordion";
import { guidePath } from "@/lib/guides";
import { site } from "@/lib/site";

function GuideLink({ slug, children }: { readonly slug: string; readonly children: ReactNode }) {
  return (
    <a className="underline underline-offset-4" href={guidePath(slug)}>
      {children}
    </a>
  );
}

const faqs: readonly { readonly q: string; readonly a: ReactNode }[] = [
  {
    q: "What do I install on the Mac?",
    a: (
      <>
        Vetro for Mac {site.version}, the current public pre-release. Download it from this page, or use the
        Homebrew command on the{" "}
        <GuideLink slug="install-vetro-on-mac">install guide</GuideLink>. It needs macOS 26 or later, and it updates
        through Sparkle. See also{" "}
        <GuideLink slug="control-mac-from-iphone">how to control your Mac from your iPhone</GuideLink>.
      </>
    ),
  },
  {
    q: "Where is Vetro for iPhone and iPad?",
    a: (
      <>
        This site does not offer that download. Published GitHub releases are disk images for the Mac. Official
        builds of Vetro for iPhone and iPad use StoreKit 2. The app is in the same repository. Building it is
        documented in the{" "}
        <a className="underline underline-offset-4" href={site.selfBuildUrl}>
          self-building guide
        </a>
        .{" "}
        <GuideLink slug="control-mac-from-iphone">How to control your Mac from your iPhone</GuideLink>.
      </>
    ),
  },
  {
    q: "Which systems does it require?",
    a: (
      <>
        Vetro for Mac needs macOS 26 or later. Vetro for iPhone and iPad needs iOS 26 or iPadOS 26 or later.
        Fold-aware layouts are enabled on iOS 27.1 and later.{" "}
        <GuideLink slug="install-vetro-on-mac">Install guide</GuideLink>.
      </>
    ),
  },
  {
    q: "Do I open a port on my router?",
    a: (
      <>
        No. Local sessions stay on the network. Tailscale uses your mesh. A Cloudflare Tunnel makes an outbound
        connection with cloudflared. The Mac does not open a port on your router.{" "}
        <GuideLink slug="use-mac-from-another-room">Use your Mac from another room</GuideLink>.
      </>
    ),
  },
  {
    q: "What does Cloudflare see?",
    a: (
      <>
        On a tunnel, Cloudflare terminates the outer TLS session. Vetro frames are already encrypted. The edge does
        not receive the display or the input in the clear. If you turn on Cloudflare Access, the Mac checks the
        Access token before the WebSocket upgrade.{" "}
        <GuideLink slug="how-vetro-encryption-works">How Vetro keeps a session private</GuideLink>.
      </>
    ),
  },
  {
    q: "Can it unlock my Mac or see Secure Input?",
    a: (
      <>
        No. Vetro does not bypass the Lock Screen, Secure Input fields, or FileVault. Screen Recording and
        Accessibility are ordinary macOS permissions. Missing Accessibility permission forces view-only.{" "}
        <GuideLink slug="how-vetro-encryption-works">Privacy guide</GuideLink>.
      </>
    ),
  },
  {
    q: "What does Personal cost?",
    a: (
      <>
        The fallback prices in Vetro for iPhone and iPad are $24.99 a year or $49.99 once, in US dollars. Personal
        is the paid tier. It covers unlimited Macs, Device Groups, Tailscale, and a Cloudflare Tunnel you run.
        Device Groups are collections of paired Macs you name yourself. Vetro for Mac stays free. A Comonad-hosted
        relay is specified for later and is not in this beta.{" "}
        <GuideLink slug="use-mac-when-away">Reach your Mac when you are not at home</GuideLink>.
      </>
    ),
  },
  {
    q: "How do I report a security issue?",
    a: (
      <>
        Email {site.securityEmail} or open a private GitHub Security Advisory. Include steps, the version, and the
        impact. Do not file a public issue for a vulnerability.{" "}
        <GuideLink slug="how-vetro-encryption-works">Privacy guide</GuideLink>.
      </>
    ),
  },
];

export function Faq() {
  return (
    <section className="border-t border-border" id="faq">
      <div className="mx-auto grid max-w-6xl md:grid-cols-[0.7fr_1.3fr]">
        <div className="px-4 py-16 md:px-6 md:py-20">
          <p className="font-mono text-xs text-muted-foreground">FAQ</p>
          <h2 className="mt-3 text-3xl tracking-tight md:text-4xl">Questions</h2>
        </div>
        <div className="border-t border-border px-4 md:border-t-0 md:border-l md:px-6">
          <Accordion collapsible type="single">
            {faqs.map((item) => (
              <AccordionItem key={item.q} value={item.q}>
                <AccordionTrigger>{item.q}</AccordionTrigger>
                <AccordionContent className="text-base leading-7">{item.a}</AccordionContent>
              </AccordionItem>
            ))}
          </Accordion>
        </div>
      </div>
    </section>
  );
}
