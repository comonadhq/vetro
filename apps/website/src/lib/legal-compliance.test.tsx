import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { renderToStaticMarkup } from "react-dom/server";

import PrivacyLayout from "@/app/privacy/layout";
import PrivacyPolicyPage from "@/app/privacy/page";
import TermsLayout from "@/app/terms/layout";
import TermsOfUsePage, { metadata as termsPageMetadata } from "@/app/terms/page";
import sitemap from "@/app/sitemap";
import { Plans } from "@/components/home/features";
import { SiteFooter } from "@/components/site-footer";
import { SiteHeader } from "@/components/site-header";
import { WaitlistForm } from "@/components/ui/waitlist-form";
import { companyDetails } from "@/lib/company";
import { plans } from "@/lib/features";
import { llmsTxt } from "@/lib/llms";
import { planDisclosure, usdPriceNote } from "@/lib/page-copy";
import { privacyPolicy } from "@/lib/privacy-policy";
import { plainText } from "@/lib/rich-text";
import { site } from "@/lib/site";
import { termsOfUse } from "@/lib/terms-of-use";
import { publicRelease } from "@/lib/test-release";

const release = publicRelease();

function visibleText(markup: string) {
  return markup
    .replaceAll(/<[^>]+>/g, "")
    .replaceAll("&amp;", "&")
    .replaceAll("&#x27;", "'")
    .replaceAll("&quot;", '"')
    .replaceAll("&apos;", "'")
    .replaceAll("&#39;", "'")
    .replaceAll(/\s+/g, " ")
    .trim();
}

function sectionText(markup: string, id: string) {
  const match = new RegExp(`<section[^>]*aria-labelledby="${id}"[^>]*>([\\s\\S]*?)<\\/section>`).exec(markup);
  assert.ok(match?.[1], `missing section ${id}`);
  return visibleText(match[1]);
}

const statutoryFooter =
  "Vetro is made by Comonad Limited, a company registered in England and Wales, company number 15713725. Registered office: 71-75 Shelton Street, Covent Garden, London WC2H 9JQ. VAT number: GB 519 2326 95. Email: security@comonad.co.uk.";

test("every website footer names the statutory company details [control:site-company-footer]", () => {
  assert.equal(companyDetails, statutoryFooter);
  const footer = visibleText(renderToStaticMarkup(<SiteFooter />));
  assert.ok(footer.includes(statutoryFooter), footer);
  const privacy = visibleText(
    renderToStaticMarkup(
      <PrivacyLayout>
        <PrivacyPolicyPage />
      </PrivacyLayout>,
    ),
  );
  assert.ok(privacy.includes(statutoryFooter), privacy);
  const terms = visibleText(
    renderToStaticMarkup(
      <TermsLayout>
        <TermsOfUsePage />
      </TermsLayout>,
    ),
  );
  assert.ok(terms.includes(statutoryFooter), terms);
});

test("the privacy policy carries the UK GDPR Article 13 redlines [control:site-privacy-uk-gdpr]", () => {
  const markup = renderToStaticMarkup(<PrivacyPolicyPage />);
  assert.match(visibleText(markup), /Updated 1 January 2027/);

  const controller = sectionText(markup, "who-is-responsible");
  assert.ok(
    controller.includes(
      "Comonad Limited, company number 15713725, registered office 71-75 Shelton Street, Covent Garden, London WC2H 9JQ, is the controller for personal data described in this policy that we receive. ICO registration: ZB690438. Contact: security@comonad.co.uk.",
    ),
  );

  const voiceprint = sectionText(markup, "voiceprint");
  assert.ok(
    voiceprint.includes(
      "If you set up voice verification for Ask, Vetro for Mac records a few short phrases and stores a mathematical profile of your voice in the Mac's Data Protection Keychain. No audio is saved. The profile stays on your Mac and is never sent to Comonad Limited or anyone else. You can turn voiceprint checks off or remove the profile at any time with Remove Voiceprint in the Mac settings. Removing it deletes the profile from the Keychain. Turning the checks off keeps the profile, and it can stay in the Keychain after you delete the app.",
    ),
  );

  const bases = sectionText(markup, "lawful-bases");
  assert.ok(bases.includes("Release waiting list: your consent (UK GDPR Art 6(1)(a)). You can withdraw it at any time by unsubscribing or emailing us."));
  assert.ok(
    bases.includes(
      "Sending the confirmation email, preventing abuse of the signup forms (including Cloudflare Turnstile), serving downloads and updates, and counting site visits: our legitimate interests in running, securing and understanding the use of this website (Art 6(1)(f)).",
    ),
  );
  assert.ok(
    bases.includes(
      "Answering your emails: our legitimate interests in responding to you, or taking steps at your request before a contract (Art 6(1)(b)).",
    ),
  );
  assert.ok(bases.includes("Keeping records we must keep by law: legal obligation (Art 6(1)(c))."));

  const website = sectionText(markup, "website");
  assert.ok(
    website.includes(
      "This site counts page views, outbound link clicks and file downloads with Plausible Analytics. Plausible uses no cookies and does not store information on your device. To count visits it processes your IP address and browser user agent to create a daily identifier, then discards the raw values. Plausible acts as our processor.",
    ),
  );
  assert.ok(
    website.includes(
      "Our signup forms use Cloudflare Turnstile to block automated abuse. Turnstile may store or read limited information on your device for security checks. Cloudflare processes your IP address and browser signals for this purpose.",
    ),
  );

  assert.ok(website.includes("so Comonad Limited can send your setup guide and emails about the Vetro 1.0 App Store launch."));
  assert.match(sectionText(markup, "third-party-services"), /Connected assistants: .* its own AI service/);
  assert.match(sectionText(markup, "international-transfers"), /Google hosts the mailbox/);

  const transfers = sectionText(markup, "international-transfers");
  for (const sentence of [
    "Resend (email and waiting list): Resend stores this data in the United States. We rely on the EU standard contractual clauses with the UK Addendum, and Resend also participates in the UK Extension to the EU-U.S. Data Privacy Framework.",
    "Vercel (website hosting and update feed): Vercel primarily processes data in the United States and may also process it in other countries. We rely on the EU standard contractual clauses with the UK Addendum. Vercel also participates in the EU-U.S. Data Privacy Framework, including for data from the UK.",
    "Cloudflare (Turnstile and DNS): Cloudflare operates a global network and may process data in the United States and other countries. We rely on the UK Extension to the EU-U.S. Data Privacy Framework and on the EU standard contractual clauses with the UK Addendum.",
    "Plausible (website analytics): Plausible is based in Estonia and processes and stores visitor data in the European Union. Transfers to the EU and the rest of the European Economic Area are covered by the UK's adequacy regulations.",
    "GitHub (downloads and updates): When you download Vetro or an update, you connect directly to GitHub, which may process your IP address and related request data in the United States and other countries. GitHub relies on the UK Extension to the EU-U.S. Data Privacy Framework and on the EU standard contractual clauses.",
    "You can ask us for a copy of, or information about, these safeguards by emailing security@comonad.co.uk.",
  ]) {
    assert.ok(transfers.includes(sentence), sentence);
  }
  assert.ok(!transfers.includes("UK International Data Transfer Agreement"), transfers);

  const rights = sectionText(markup, "your-rights");
  assert.ok(
    rights.includes(
      "You can ask us for access to your personal data, and to correct, erase or restrict it. You can object to processing based on legitimate interests, ask for portability, and withdraw consent at any time. Email security@comonad.co.uk. We will reply within one month. Most Vetro data stays on your own devices, and the sections above explain how to remove it.",
    ),
  );

  const complaints = sectionText(markup, "complaints");
  assert.ok(
    complaints.includes(
      "If you are unhappy with how we handle your data, you can complain to us at security@comonad.co.uk. We will acknowledge your complaint within 30 days and tell you the outcome without undue delay. You also have the right to complain to the Information Commission (ICO), the UK regulator: ico.org.uk, or 4th Floor, No.3 Circle Square, 5 Hawkshaw Street, Manchester M1 7BL.",
    ),
  );
  assert.equal(privacyPolicy.updated, "2027-01-01");
});

test("the website publishes Vetro Terms of Use at /terms with a cancel anchor [control:site-terms]", () => {
  const urls = sitemap().map((entry) => entry.url);
  assert.ok(urls.includes(`${site.url}/terms`), "sitemap must include /terms");
  const footer = renderToStaticMarkup(<SiteFooter />);
  assert.match(footer, /href="\/terms"/);
  const header = renderToStaticMarkup(<SiteHeader />);
  assert.match(header, /href="\/terms"/);
  assert.match(llmsTxt(release), new RegExp(`${site.url.replaceAll(".", "\\.")}/terms`));

  const markup = renderToStaticMarkup(<TermsOfUsePage />);
  const text = visibleText(markup);
  assert.match(markup, /<h1[^>]*>Vetro Terms of Use<\/h1>/);
  assert.match(text, /Last updated: 1 January 2027/);
  assert.equal(termsOfUse.updated, "2027-01-01");
  assert.match(markup, /id="cancel"/);

  const expected = [
    "Vetro and Vetro for Mac are made by Comonad Limited, company number 15713725, registered office 71-75 Shelton Street, Covent Garden, London WC2H 9JQ, VAT GB 519 2326 95. Contact: security@comonad.co.uk.",
    "The Vetro source code is licensed under the MIT License. If you build or use the source code, the MIT License applies to that code. These terms apply to the Vetro apps we distribute, including the App Store version of Vetro for iPhone and iPad and the Vetro for Mac downloads, and to this website. If you downloaded Vetro from the App Store, Apple's terms for App Store downloads also apply. If they conflict with these terms on a matter these terms cover, these terms apply between you and us, except where Apple's terms are required.",
    "We give you a personal, non-exclusive, non-transferable licence to install and use the apps we distribute on Apple devices you own or control, for your own lawful purposes. The MIT License separately allows wider use of the source code.",
    "Vetro for Mac is free. The App Store version of Vetro for iPhone and iPad needs a plan to control your Mac. You can choose a yearly subscription or a one-time purchase. The yearly subscription starts with 3 free days if you are eligible. When the free days end, Apple charges the yearly price unless you cancel at least 24 hours before they end. The subscription renews automatically each year at the price shown in the App Store until you cancel. To stop a renewal, cancel at least 24 hours before the renewal date, because Apple can charge up to 24 hours before it. The yearly price can go up. For a subscription in the UK, Apple's UK terms say that Apple emails you at least 30 days before, and that you can cancel without charge before the new price starts. The one-time purchase does not renew and has no trial. It does not cancel a yearly subscription that you already have. Prices are shown in your App Store currency and include any taxes Apple charges, except in the United States and Canada, where any tax is added to the price. Apple takes payment and manages subscriptions. You can cancel at any time in your Apple Account subscription settings, or with Cancel Subscription in Vetro. On your iPhone or iPad, open the Settings app, tap your name, then Subscriptions. In Vetro, open Settings, then Plan. If your plan ends, your paired Macs stay in the app.",
    "Apple handles refund requests for App Store purchases under its own policies. This does not affect your rights under the Consumer Rights Act 2015 or, where it applies, your cancellation rights under the Consumer Contracts (Information, Cancellation and Additional Charges) Regulations 2013 and the subscription rules in the Digital Markets, Competition and Consumers Act 2024. If you bought a subscription in the UK on or after 1 January 2027, Apple's UK terms also let you withdraw, without giving a reason, within 14 days of the date of your receipt, of the end of your free days and of each yearly renewal. Open your Apple Account, then Purchase History, select the subscription, choose Withdraw Transaction and follow the steps to confirm. You can also send Apple a clear statement that you withdraw. If you withdraw within 14 days after you subscribe, Apple refunds any payment you have made. If you withdraw later, within 14 days after your free days end or after a yearly renewal, Apple refunds that payment less a proportionate amount for the service already provided.",
    "If you are a consumer, the Consumer Rights Act 2015 gives you rights, including that digital content must be of satisfactory quality, fit for purpose and as described. Nothing in these terms or the MIT License limits those rights. If digital content we supply damages your device or other digital content because we failed to use reasonable care and skill, you may be entitled to repair or compensation under section 46 of that Act.",
    "Only use Vetro to access Macs you own or are authorised to control. Do not use it to break the law, to access anyone else's device or data without permission, or to interfere with the security of any system.",
    "Pre-release versions may contain faults. We may update the apps to fix problems, keep them secure or add features. Vetro for Mac checks for signed updates automatically.",
    "Tailscale, Cloudflare, Apple iCloud, Hugging Face and GitHub are provided by those companies under their own terms. You are responsible for your accounts with them.",
    "We do not exclude or limit liability for death or personal injury caused by our negligence, for fraud or fraudulent misrepresentation, or for anything else that cannot be excluded or limited under English law. Subject to that, if you are a consumer we are responsible for loss or damage you suffer that is a foreseeable result of our breaking these terms or failing to use reasonable care and skill, and we are not responsible for business losses. If you use Vetro for business, we are not liable for loss of profit, revenue, business, goodwill or data, or for indirect or consequential loss, and our total liability is limited to the greater of the amount you paid for Vetro in the 12 months before the claim and £50.",
    'To the extent the MIT License applies to source code you obtain and use under it, it is provided "as is". This does not affect the rights of consumers under section 6 above.',
    "We may change these terms. If a change materially affects a paid plan, we will give reasonable notice where we can.",
    "These terms are governed by the law of England and Wales. If you are a consumer living in Scotland or Northern Ireland, you may also bring proceedings in your local courts, and you keep the protection of any mandatory consumer laws of the place where you live.",
  ];
  for (const sentence of expected) {
    assert.ok(text.includes(sentence), sentence);
  }
  assert.equal(termsPageMetadata.alternates?.canonical, `${site.url}/terms`);
});

test("the terms page, which the App Store app opens, links only to us and to the licence of Apple [control:site-terms-frame]", () => {
  const page = renderToStaticMarkup(
    <TermsLayout>
      <TermsOfUsePage />
    </TermsLayout>,
  );
  const links = new Set([...page.matchAll(/href="([^"]+)"/g)].map((match) => match[1] ?? ""));
  assert.deepEqual(
    [...links].sort(),
    ["https://www.apple.com/legal/internet-services/itunes/dev/stdeula/", `mailto:${site.securityEmail}`],
  );
  assert.doesNotMatch(visibleText(page), /github\.com|build from source/i);
});

test("the pricing section and waitlist form carry the launch disclosures [control:site-plan-disclosure]", () => {
  assert.equal(
    usdPriceNote,
    "Prices shown in US dollars; the App Store shows the price in your local currency. It includes any applicable taxes, except in the United States and Canada, where any tax is added to the price.",
  );
  const plansMarkup = visibleText(renderToStaticMarkup(<Plans />));
  assert.ok(plansMarkup.includes(usdPriceNote), plansMarkup);
  assert.ok(plansMarkup.includes(plainText(planDisclosure)), plansMarkup);
  assert.ok(!plansMarkup.includes("[UK price]"), plansMarkup);
  assert.ok(!plansMarkup.includes("[date]"), plansMarkup);
  const plansHtml = renderToStaticMarkup(<Plans />);
  assert.match(plansHtml, /<a[^>]+href="\/terms#cancel"[^>]*>See how to cancel/);
  assert.match(plansHtml, /<a[^>]+href="https:\/\/reportaproblem\.apple\.com"/);
  assert.ok(
    plansMarkup.includes(
      "Refunds are handled by Apple at reportaproblem.apple.com and do not affect your statutory rights.",
    ),
    plansMarkup,
  );
  assert.ok(plans.some((plan) => plan.cadence.includes("US dollars") || plan.body.some((run) => run.text.includes("US dollars"))));

  const form = visibleText(renderToStaticMarkup(<WaitlistForm source="hero" turnstileSiteKey={null} />));
  assert.ok(
    form.includes(
      "We'll email you a link to confirm. After that, you get your setup guide and emails about the Vetro 1.0 App Store launch. We won't use your address for anything else. Unsubscribe or ask for deletion at any time. Privacy policy.",
    ),
    form,
  );
  assert.match(renderToStaticMarkup(<WaitlistForm source="hero" turnstileSiteKey={null} />), /href="\/privacy"/);
});

test("README and self-build docs name macOS 27, the price note and no relay", () => {
  const readme = readFileSync(join("..", "..", "README.md"), "utf8");
  assert.match(readme, /macOS 27/);
  assert.doesNotMatch(readme, /macOS 26/);
  assert.ok(readme.includes(usdPriceNote));

  const selfBuild = readFileSync(join("..", "..", "docs", "self-building.md"), "utf8");
  assert.doesNotMatch(selfBuild, /Relays that Comonad hosts/);
  assert.match(selfBuild, /Comonad Limited hosts no relay servers/);
});
