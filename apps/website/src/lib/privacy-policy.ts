import { link, text, type TextRun } from "@/lib/rich-text";
import { websiteAnalyticsNote } from "@/lib/page-copy";
import { site } from "@/lib/site";

export type PrivacyPolicySection = {
  readonly id: string;
  readonly heading: string;
  readonly paragraphs: readonly (readonly TextRun[])[];
  readonly bullets?: readonly (readonly TextRun[])[];
};

export const privacyPolicy = {
  path: "/privacy",
  title: "Privacy policy",
  documentTitle: "Privacy policy | Vetro for Mac",
  description:
    "How Vetro handles remote sessions, voice, model downloads, iCloud alerts, purchases and release emails. Learn what stays on your devices and how to remove it.",
  updated: "2027-01-01",
  lead:
    "Comonad Limited makes Vetro (for iPhone and iPad) and Vetro for Mac. Vetro uses no Vetro account, runs no Comonad relay servers, and includes no analytics, ads, or tracking code of our own.",
  sections: [
    {
      id: "who-is-responsible",
      heading: "Who is responsible",
      paragraphs: [
        [
          text(
            "Comonad Limited, company number 15713725, registered office 71-75 Shelton Street, Covent Garden, London WC2H 9JQ, is the controller for personal data described in this policy that we receive. ICO registration: ZB690438. Contact: ",
          ),
          link(site.securityEmail, `mailto:${site.securityEmail}`),
          text("."),
        ],
      ],
    },
    {
      id: "what-stays-on-your-devices",
      heading: "What stays on your devices",
      paragraphs: [
        [
          text(
            "On your local Wi-Fi network, Vetro connects directly to your Mac without sending traffic through Comonad servers. Video, audio, input, clipboard sync, and file transfers are encrypted end to end on your devices with the Noise protocol.",
          ),
        ],
        [
          text(
            "Pairing keys, paired Mac records, and app preferences stay on your iPhone, iPad, and Mac. When you use the microphone of Vetro, to dictate or to ask your Mac for a step, your iPhone or iPad turns your speech into text. Only the text goes to your Mac.",
          ),
        ],
        [
          text(
            "While sharing, Vetro for Mac uses Bonjour to help nearby devices find it. Other devices on the same local network can see your Mac’s name and an identifier. They still need your approval to pair.",
          ),
        ],
        [
          text(
            "When you turn on Ask, Vetro can read controls in the front window using Accessibility. If you start dictation, Vetro uses the Mac microphone you choose and transcribes speech on your Mac. If you choose to analyse a window image, Vetro uses Screen Recording permission and processes the image on your Mac. If you connect an assistant, it gets only what you choose to share with it, as described below. By default, you review each proposed action before Vetro performs it. If you choose Destructive steps only, Vetro performs steps that you can take back without asking first.",
          ),
        ],
        [
          text(
            "During a session, your paired device can receive window titles, progress and questions. A command approval includes the command and its folder. Vetro sends these details over the encrypted connection. When you ask Vetro to enter text into another app, that app handles the text under its own privacy policy.",
          ),
        ],
        [
          text(
            "The Mac activity log can include device names, times, unlocks, approval results and the names of files or apps you removed. The approval log leaves out the command and the text of the question. The Computer Status widget stores the last reported disk space, memory, CPU and battery readings on your iPhone or iPad.",
          ),
        ],
        [
          text(
            "If you enable Unlock With iPhone, Vetro stores your Mac login password in the macOS Keychain. The password stays on the Mac and can remain in the Keychain after you delete the app.",
          ),
        ],
      ],
    },
    {
      id: "voiceprint",
      heading: "Voice recognition on your Mac (voiceprint)",
      paragraphs: [
        [
          text(
            "If you set up voice verification for Ask, Vetro for Mac records a few short phrases and stores a mathematical profile of your voice in the Mac's Data Protection Keychain. No audio is saved. The profile stays on your Mac and is never sent to Comonad Limited or anyone else. You can turn voiceprint checks off or remove the profile at any time with Remove Voiceprint in the Mac settings. Removing it deletes the profile from the Keychain. Turning the checks off keeps the profile, and it can stay in the Keychain after you delete the app.",
          ),
        ],
      ],
    },
    {
      id: "third-party-services",
      heading: "Data sent to third-party services",
      paragraphs: [
        [
          text(
            "Vetro uses Apple services for purchases. Both apps can check whether you are signed in to iCloud. You choose whether to use alerts, remote routes and model downloads.",
          ),
        ],
      ],
      bullets: [
        [
          text(
            "Approval alerts are off by default. Both devices need the same Apple Account. When you enable alerts and there is no open session, the Mac can write an alert to your private CloudKit database in iCloud. Apple can see a routing address for the pairing and how often it receives alerts. The request ID and expiry time are encrypted.",
          ),
        ],
        [
          text(
            "The Apple Push Notification service delivers a generic message, “A Mac needs your answer.” The notification omits the Mac name and command. Request details and your answer travel only through the encrypted Vetro session. During an existing session, your iPhone or iPad can show the same message locally.",
          ),
        ],
        [
          text(
            "Apple supplies language files for on-device speech recognition. For optional text, vision and speech models on Mac, Vetro contacts Hugging Face and its download providers. They receive your IP address and the file or version you request. Vetro does not send them your recordings, transcripts, screen images or prompts. Daily model update checks are optional.",
          ),
        ],
        [
          text(
            "Connected assistants: in Vetro for Mac you can connect an assistant on your Mac, such as Codex, OpenCode, Claude Code, Cursor or Visual Studio Code, to one app for up to 10 minutes. It can ask for control names, visible text, menu commands and, if you allow it, a picture of the window. You see each item before you share it. The assistant can send what you share to its own AI service, under the terms and privacy policy of that service.",
          ),
        ],
        [
          text(
            "Built-in Tailscale node: on iPhone and iPad the default node name comes from your device model, on Mac it defaults to your Mac computer name, and both apps let you enter a custom node name. When you sign in to Tailscale inside Vetro or Vetro for Mac, the built-in Tailscale node sends that node name, your system and its version, IP addresses, and node keys to your own Tailscale account. Tailscale Inc. keeps and processes that data under your Tailscale account. Session traffic over Tailscale remains end-to-end encrypted with Noise.",
          ),
        ],
        [
          text(
            "Cloudflare Tunnel and Cloudflare Access: you can use a named Cloudflare Tunnel and Cloudflare Access with your own Cloudflare account, or turn on a temporary Quick Tunnel without a Cloudflare account. Vetro sends the sign-in or tunnel connection data to Cloudflare, Inc. Session traffic remains end-to-end encrypted with Noise.",
          ),
        ],
        [
          text(
            "Apple App Store prices, entitlements, and purchases: when you open the payment page, check your plan, restore purchases, start the trial, or buy the plan, Vetro contacts Apple to load local prices and verify your plan. Apple handles each yearly subscription, with any free days, and each one-time purchase through the App Store. Comonad Limited does not receive your payment card details or billing address.",
          ),
        ],
        [
          text(
            "On-device dictation language models: with the microphone of Vetro, for dictation and for Ask, your speech stays on your iPhone or iPad. If the speech model for a language is not yet installed, iOS downloads it from Apple after you agree. The microphone on the iPhone or iPad keyboard is Apple dictation. It follows your Apple settings and the Apple privacy policy.",
          ),
        ],
        [
          text(
            "Vetro for Mac updates and optional cloudflared download: Vetro for Mac automatically checks the HTTPS update feed on this website for signed update archives hosted on GitHub, and also checks when you ask it to check for updates. If you turn on Cloudflare Tunnel, Vetro for Mac downloads the pinned cloudflared binary from GitHub. This website and GitHub receive standard HTTP request data, such as your IP address, to serve those files.",
          ),
        ],
      ],
    },
    {
      id: "website",
      heading: "This website",
      paragraphs: [
        [text(websiteAnalyticsNote)],
        [
          text(
            "Plausible also records the page address, the page you came from, your browser, operating system and device type, your approximate location (country, region and city, worked out from your IP address), how far you scroll and how long the page is open.",
          ),
        ],
        [
          text(
            "Our signup forms use Cloudflare Turnstile to block automated abuse. Turnstile may store or read limited information on your device for security checks. Cloudflare processes your IP address and browser signals for this purpose.",
          ),
        ],
        [
          text(
            "If you choose the light or dark look or pause the animation, this site saves that choice in your browser. You can remove it at any time by clearing the data of this site in your browser.",
          ),
        ],
        [
          text(
            "Release waiting list: if you enter your email address on this website to receive a setup guide and a Vetro 1.0 App Store launch notice, we pass your email address to Resend to send a confirmation email containing a short-lived signed token, and our rate limiter briefly hashes your IP address and email in memory with an ephemeral key to stop abuse. When Cloudflare Turnstile verification is active on the signup forms, the form loads the Cloudflare Turnstile widget and our server sends the verification token and your IP address to Cloudflare, Inc. to block automated abuse. Nothing is stored in our contact list until you confirm on the verification page. After confirmation, Resend stores your email address, your setup guide preferences (Mac type, device, route preference, and workflow focus, or our default values if you did not choose them), the code of your guide, the form you used and the time you confirmed, so Comonad Limited can send your setup guide and emails about the Vetro 1.0 App Store launch.",
          ),
        ],
      ],
    },
    {
      id: "lawful-bases",
      heading: "Why we may use your data",
      paragraphs: [
        [
          text("We use personal data only where UK GDPR gives us a lawful basis:"),
        ],
      ],
      bullets: [
        [
          text(
            "Release waiting list: your consent (UK GDPR Art 6(1)(a)). You can withdraw it at any time by unsubscribing or emailing us.",
          ),
        ],
        [
          text(
            "Sending the confirmation email, preventing abuse of the signup forms (including Cloudflare Turnstile), serving downloads and updates, and counting site visits: our legitimate interests in running, securing and understanding the use of this website (Art 6(1)(f)).",
          ),
        ],
        [
          text(
            "Answering your emails: our legitimate interests in responding to you, or taking steps at your request before a contract (Art 6(1)(b)).",
          ),
        ],
        [
          text("Keeping records we must keep by law: legal obligation (Art 6(1)(c))."),
        ],
      ],
    },
    {
      id: "international-transfers",
      heading: "Where your data is processed",
      paragraphs: [
        [
          text(
            "Resend (email and waiting list): Resend stores this data in the United States. We rely on the EU standard contractual clauses with the UK Addendum, and Resend also participates in the UK Extension to the EU-U.S. Data Privacy Framework.",
          ),
        ],
        [
          text(
            "Google (our mailbox): Google hosts the mailbox for security@comonad.co.uk and may process the emails you send us in the United States and other countries. Google participates in the UK Extension to the EU-U.S. Data Privacy Framework.",
          ),
        ],
        [
          text(
            "Vercel (website hosting and update feed): Vercel primarily processes data in the United States and may also process it in other countries. We rely on the EU standard contractual clauses with the UK Addendum. Vercel also participates in the EU-U.S. Data Privacy Framework, including for data from the UK.",
          ),
        ],
        [
          text(
            "Cloudflare (Turnstile and DNS): Cloudflare operates a global network and may process data in the United States and other countries. We rely on the UK Extension to the EU-U.S. Data Privacy Framework and on the EU standard contractual clauses with the UK Addendum.",
          ),
        ],
        [
          text(
            "Plausible (website analytics): Plausible is based in Estonia and processes and stores visitor data in the European Union. Transfers to the EU and the rest of the European Economic Area are covered by the UK's adequacy regulations.",
          ),
        ],
        [
          text(
            "GitHub (downloads and updates): When you download Vetro or an update, you connect directly to GitHub, which may process your IP address and related request data in the United States and other countries. GitHub relies on the UK Extension to the EU-U.S. Data Privacy Framework and on the EU standard contractual clauses.",
          ),
        ],
        [
          text(
            "You can ask us for a copy of, or information about, these safeguards by emailing security@comonad.co.uk.",
          ),
        ],
      ],
    },
    {
      id: "retention",
      heading: "Data retention",
      paragraphs: [
        [
          text(
            "Comonad Limited does not store your remote session traffic, pairing keys, or device records on our servers.",
          ),
        ],
        [
          text(
            "The Mac requests deletion of alert records when a device connects or the wait ends. It retries unfinished deletions when it next has access to iCloud. Turning off alerts on your iPhone or iPad requests removal of that installation’s subscriptions. Cleanup can take longer if a device is offline or the app closes.",
          ),
        ],
        [
          text(
            "Downloaded models stay in Application Support on your Mac until removed. Ask can keep a separate list of up to 100 recent action types, times and results for 1, 7 or 30 days, depending on your settings. Vetro removes older entries when it starts, when Ask adds an entry or when you open the list.",
          ),
        ],
        [
          text(
            "Local preferences, pairing keys, paired Mac records, and saved Cloudflare credentials stay on your devices until you remove them. Signing out of Tailscale clears local tailnet state files, while keeping your saved pairings and local pairing keys. On iPhone and iPad, Keychain entries for paired Macs and saved Cloudflare Access credentials can survive app deletion unless you remove them first, and the local device identity key can remain in the Keychain even after you remove paired Macs and delete the app. On Mac, a manually configured tunnel stores both its tunnel token and a separate tunnel configuration entry (which can include allowed email addresses) in the macOS Keychain; both entries and the Mac identity key can remain in the macOS Keychain after you stop a tunnel, revoke devices, or remove app files.",
          ),
        ],
        [
          text(
            "Data held in your Tailscale account, your Cloudflare account, or your Apple account follows your settings and each provider's retention rules. Unconfirmed verification links expire after 24 hours without adding you to our contact list, while Resend retains standard transactional delivery logs under its own retention rules. Confirmed release list addresses and setup guide preferences stay in Resend until you request deletion; unsubscribing stops future release notices while keeping your opt-out preference recorded so we do not email you again. Emails sent to Comonad Limited are kept only as long as needed to respond to your request.",
          ),
        ],
      ],
    },
    {
      id: "delete-data",
      heading: "How to delete your data",
      paragraphs: [
        [
          text(
            "You can remove your pairings, local settings, saved credentials, and third-party account records using the controls below, subject to the Keychain notes listed here:",
          ),
        ],
      ],
      bullets: [
        [
          text(
            "Before deleting Vetro, open Settings, then Alerts From Your Macs, and turn it off on your iPhone or iPad. On your Mac, turn off Alert My Phone in Settings → Approvals. Leave both apps open with iCloud available so they can finish cleanup.",
          ),
        ],
        [
          text(
            "On the Mac, turn off Unlock With iPhone in Settings → Approvals to delete the saved password. Check that Vetro reports no saved password and retry if it shows a deletion error.",
          ),
        ],
        [
          text(
            "Use Remove beside a downloaded model on your Mac. In Settings → Ask → Advanced → History, set Keep Local Activity to Off to clear recent actions. This leaves the separate Mac activity log in place.",
          ),
        ],
        [
          text(
            "Voiceprint: before you delete Vetro for Mac, open Settings → Ask → Advanced → Voice → Speaker Verification and click Remove Voiceprint.",
          ),
        ],
        [
          text(
            "Tailscale node records: sign out of the tailnet in Vetro or Vetro for Mac to log out and delete local tailnet state files (saved pairings and local pairing keys stay on the device), and remove the node in your Tailscale admin console.",
          ),
        ],
        [
          text(
            "Cloudflare Access and Tunnel data: on iPhone or iPad, open the details of a paired Mac that uses a named tunnel, tap Cloudflare Sign-In, and tap Clear Saved Credentials. Removing a paired Mac also clears its saved Cloudflare Access credentials when no other paired Mac shares that hostname. If credentials were saved during a pairing attempt that did not finish, no paired Mac lists them. To clear that local Keychain entry on iPhone or iPad, tap Add Mac, tap Enter Details Instead, tap Type Each Value, enter the named tunnel address (with cf://), tap Cloudflare Sign-In, and tap Clear Saved Credentials, and also revoke the Access session or service token in your Cloudflare dashboard. On Mac, open Settings, then Remote Access, and click Stop to end a Quick Tunnel, or click Sign Out to stop a named tunnel set up through Cloudflare sign-in and clear its saved Mac Keychain credentials. For a manually configured named tunnel, Stop ends the tunnel while leaving both the tunnel token and the separate tunnel configuration entry (which can include allowed email addresses) in the macOS Keychain, where you can remove both entries with Keychain Access or by clicking Sign Out. Delete named tunnels and revoke Cloudflare Access sessions or service tokens in your Cloudflare dashboard.",
          ),
        ],
        [
          text(
            "Paired devices and Keychain keys: in Vetro for Mac, open Settings, then Devices, and click Remove beside each paired device. On iPhone or iPad, open the details of each paired Mac, tap Remove Mac, and clear saved Cloudflare credentials before deleting the app, because iOS and iPadOS Keychain items can survive app deletion. The local device identity key on iPhone or iPad can remain in the iOS or iPadOS Keychain after you remove paired Macs and delete the app, and the Mac identity key can remain in the macOS Keychain until removed in Keychain Access.",
          ),
        ],
        [
          text(
            "Release waiting list: use the unsubscribe link in any release email to stop future notices while keeping your opt-out recorded, or email ",
          ),
          link(site.securityEmail, `mailto:${site.securityEmail}`),
          text(" to delete your contact record and setup guide preferences from Resend."),
        ],
        [
          text(
            "Local app files and preferences: delete the Vetro app from your iPhone or iPad, or remove Vetro for Mac and its preferences and application support files from your Mac.",
          ),
        ],
      ],
    },
    {
      id: "your-rights",
      heading: "Your rights",
      paragraphs: [
        [
          text(
            "You can ask us for access to your personal data, and to correct, erase or restrict it. You can object to processing based on legitimate interests, ask for portability, and withdraw consent at any time. Email ",
          ),
          link(site.securityEmail, `mailto:${site.securityEmail}`),
          text(
            ". We will reply within one month. Most Vetro data stays on your own devices, and the sections above explain how to remove it.",
          ),
        ],
      ],
    },
    {
      id: "complaints",
      heading: "Complaints",
      paragraphs: [
        [
          text("If you are unhappy with how we handle your data, you can complain to us at "),
          link(site.securityEmail, `mailto:${site.securityEmail}`),
          text(
            ". We will acknowledge your complaint within 30 days and tell you the outcome without undue delay. You also have the right to complain to the Information Commission (ICO), the UK regulator: ",
          ),
          link("ico.org.uk", "https://ico.org.uk"),
          text(", or 4th Floor, No.3 Circle Square, 5 Hawkshaw Street, Manchester M1 7BL."),
        ],
      ],
    },
    {
      id: "contact",
      heading: "Contact",
      paragraphs: [
        [
          text("Vetro is made by "),
          link("Comonad Limited", site.comonadUrl),
          text(". For privacy questions or data enquiries, email "),
          link(site.securityEmail, `mailto:${site.securityEmail}`),
          text("."),
        ],
      ],
    },
  ] satisfies readonly PrivacyPolicySection[],
} as const;
