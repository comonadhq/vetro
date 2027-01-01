import { link, text, type TextRun } from "@/lib/rich-text";
import { site } from "@/lib/site";

export type TermsSection = {
  readonly id: string;
  readonly heading: string;
  readonly paragraphs: readonly (readonly TextRun[])[];
};

const appleLicence = "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/";

export const termsOfUse = {
  path: "/terms",
  title: "Vetro Terms of Use",
  documentTitle: "Vetro Terms of Use",
  description:
    "Terms for the Vetro apps that Comonad Limited distributes, including the App Store plan, cancellation, refunds and consumer rights.",
  updated: "2027-01-01",
  sections: [
    {
      id: "who-we-are",
      heading: "1. Who we are",
      paragraphs: [
        [
          text(
            "Vetro and Vetro for Mac are made by Comonad Limited, company number 15713725, registered office 71-75 Shelton Street, Covent Garden, London WC2H 9JQ, VAT GB 519 2326 95. Contact: ",
          ),
          link(site.securityEmail, `mailto:${site.securityEmail}`),
          text("."),
        ],
      ],
    },
    {
      id: "licence",
      heading: "2. These terms and the open-source licence",
      paragraphs: [
        [
          text(
            "The Vetro source code is licensed under the MIT License. If you build or use the source code, the MIT License applies to that code. These terms apply to the Vetro apps we distribute, including the App Store version of Vetro for iPhone and iPad and the Vetro for Mac downloads, and to this website. If you downloaded Vetro from the App Store, ",
          ),
          link("Apple's terms for App Store downloads", appleLicence),
          text(
            " also apply. If they conflict with these terms on a matter these terms cover, these terms apply between you and us, except where Apple's terms are required.",
          ),
        ],
      ],
    },
    {
      id: "licence-to-use",
      heading: "3. Licence to use the apps",
      paragraphs: [
        [
          text(
            "We give you a personal, non-exclusive, non-transferable licence to install and use the apps we distribute on Apple devices you own or control, for your own lawful purposes. The MIT License separately allows wider use of the source code.",
          ),
        ],
      ],
    },
    {
      id: "cancel",
      heading: "4. Plans, trial and renewal",
      paragraphs: [
        [
          text(
            "Vetro for Mac is free. The App Store version of Vetro for iPhone and iPad needs a plan to control your Mac. You can choose a yearly subscription or a one-time purchase. The yearly subscription starts with 3 free days if you are eligible. When the free days end, Apple charges the yearly price unless you cancel at least 24 hours before they end. The subscription renews automatically each year at the price shown in the App Store until you cancel. To stop a renewal, cancel at least 24 hours before the renewal date, because Apple can charge up to 24 hours before it. The yearly price can go up. For a subscription in the UK, Apple's UK terms say that Apple emails you at least 30 days before, and that you can cancel without charge before the new price starts. The one-time purchase does not renew and has no trial. It does not cancel a yearly subscription that you already have. Prices are shown in your App Store currency and include any taxes Apple charges, except in the United States and Canada, where any tax is added to the price. Apple takes payment and manages subscriptions. You can cancel at any time in your Apple Account subscription settings, or with Cancel Subscription in Vetro. On your iPhone or iPad, open the Settings app, tap your name, then Subscriptions. In Vetro, open Settings, then Plan. If your plan ends, your paired Macs stay in the app.",
          ),
        ],
      ],
    },
    {
      id: "refunds",
      heading: "5. Refunds and cancellation rights",
      paragraphs: [
        [
          text(
            "Apple handles refund requests for App Store purchases under its own policies. This does not affect your rights under the Consumer Rights Act 2015 or, where it applies, your cancellation rights under the Consumer Contracts (Information, Cancellation and Additional Charges) Regulations 2013 and the subscription rules in the Digital Markets, Competition and Consumers Act 2024. If you bought a subscription in the UK on or after 1 January 2027, Apple's UK terms also let you withdraw, without giving a reason, within 14 days of the date of your receipt, of the end of your free days and of each yearly renewal. Open your Apple Account, then Purchase History, select the subscription, choose Withdraw Transaction and follow the steps to confirm. You can also send Apple a clear statement that you withdraw. If you withdraw within 14 days after you subscribe, Apple refunds any payment you have made. If you withdraw later, within 14 days after your free days end or after a yearly renewal, Apple refunds that payment less a proportionate amount for the service already provided.",
          ),
        ],
      ],
    },
    {
      id: "legal-rights",
      heading: "6. Your legal rights",
      paragraphs: [
        [
          text(
            "If you are a consumer, the Consumer Rights Act 2015 gives you rights, including that digital content must be of satisfactory quality, fit for purpose and as described. Nothing in these terms or the MIT License limits those rights. If digital content we supply damages your device or other digital content because we failed to use reasonable care and skill, you may be entitled to repair or compensation under section 46 of that Act.",
          ),
        ],
      ],
    },
    {
      id: "acceptable-use",
      heading: "7. Acceptable use",
      paragraphs: [
        [
          text(
            "Only use Vetro to access Macs you own or are authorised to control. Do not use it to break the law, to access anyone else's device or data without permission, or to interfere with the security of any system.",
          ),
        ],
      ],
    },
    {
      id: "beta",
      heading: "8. Beta software and updates",
      paragraphs: [
        [
          text(
            "Pre-release versions may contain faults. We may update the apps to fix problems, keep them secure or add features. Vetro for Mac checks for signed updates automatically.",
          ),
        ],
      ],
    },
    {
      id: "third-parties",
      heading: "9. Third-party services",
      paragraphs: [
        [
          text(
            "Tailscale, Cloudflare, Apple iCloud, Hugging Face and GitHub are provided by those companies under their own terms. You are responsible for your accounts with them.",
          ),
        ],
      ],
    },
    {
      id: "responsibility",
      heading: "10. Our responsibility",
      paragraphs: [
        [
          text(
            "We do not exclude or limit liability for death or personal injury caused by our negligence, for fraud or fraudulent misrepresentation, or for anything else that cannot be excluded or limited under English law. Subject to that, if you are a consumer we are responsible for loss or damage you suffer that is a foreseeable result of our breaking these terms or failing to use reasonable care and skill, and we are not responsible for business losses. If you use Vetro for business, we are not liable for loss of profit, revenue, business, goodwill or data, or for indirect or consequential loss, and our total liability is limited to the greater of the amount you paid for Vetro in the 12 months before the claim and £50.",
          ),
        ],
      ],
    },
    {
      id: "open-source",
      heading: "11. Open-source disclaimer",
      paragraphs: [
        [
          text(
            'To the extent the MIT License applies to source code you obtain and use under it, it is provided "as is". This does not affect the rights of consumers under section 6 above.',
          ),
        ],
      ],
    },
    {
      id: "changes",
      heading: "12. Changes",
      paragraphs: [
        [
          text(
            "We may change these terms. If a change materially affects a paid plan, we will give reasonable notice where we can.",
          ),
        ],
      ],
    },
    {
      id: "law",
      heading: "13. Law and courts",
      paragraphs: [
        [
          text(
            "These terms are governed by the law of England and Wales. If you are a consumer living in Scotland or Northern Ireland, you may also bring proceedings in your local courts, and you keep the protection of any mandatory consumer laws of the place where you live.",
          ),
        ],
      ],
    },
  ] satisfies readonly TermsSection[],
} as const;
