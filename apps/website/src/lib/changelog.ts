import type { MacRelease } from "@/lib/mac-release";

export type NoteGroup = {
  readonly title: string;
  readonly items: readonly string[];
};

export const changelogLead = "What each public version changed, in plain words. The newest version is at the top.";

export const betaLead = "The betas had an older plan, so some of these functions needed it at that time.";

export const lastVersionWithoutAssistants = "1.0.0-rc.15";

export const nextNotes = {
  name: "1.0",
  advice: "Update both apps together when you use a tunnel.",
  adviceReason:
    "Over a Cloudflare Tunnel, 1.0 on one side doesn't connect to an older app on the other side. On your Wi-Fi and over Tailscale, an older app still connects.",
  groups: [
    {
      title: "Before you update",
      items: [
        "Vetro now needs macOS 27 on a Mac with Apple silicon, and iOS 27 or iPadOS 27.",
        "A Mac that stays on macOS 26 keeps its present version.",
        "After the update, confirm a short setup on the Mac one time. The Mac doesn't share before that, except one time after an update from the phone.",
        "If you unlock the Mac from your iPhone, pair each Mac again one time.",
      ],
    },
    {
      title: "A quicker start",
      items: [
        "Scan one code on the Mac. With a plan, the Mac then opens with no more taps.",
        "A new person learns the basic actions in the first session, on one small card. You can skip it.",
        "The first screen says if each Mac answers. For five minutes after a session, it also shows up to four windows of that Mac, and one tap opens one.",
        "If you leave Vetro while a Mac is open, the next start opens that Mac again. Settings, When Vetro Opens changes this.",
      ],
    },
    {
      title: "Control",
      items: [
        "Two clear ways to control the Mac. Pointer moves the arrow like a trackpad, and Touch taps directly on the picture.",
        "Show the full picture, or share the screen with the keyboard and trackpad. One button opens the tools.",
        "While one finger moves the pointer, the Space key is the mouse button for your other thumb.",
        "A double tap now opens files on the Mac.",
        "In Commands, type a word to find a menu command of the Mac app in front, and tap to run it.",
        "Vetro Display fits the picture area of your device and changes when you turn the device.",
        "Switch displays from the Vetro button. A Live Activity shows when you are connected.",
        "Choose a virtual gamepad for games that read raw HID input. Keyboard and mouse controls remain the default.",
      ],
    },
    {
      title: "Clear answers",
      items: [
        "When the Mac takes no input, the phone says why and gives one next step.",
        "When a session ends, the phone says if the Mac went to sleep, stopped sharing, closed Vetro or restarts for an update.",
        "When the phone loses its network, it says so, and it connects again when the network returns.",
        "Error messages say in plain words what happened and what you can do next.",
      ],
    },
    {
      title: "Voice and approvals",
      items: [
        "Open Ask Vetro on This Mac from the menu bar. Speak the name of a control, check the highlight and click Do It. You can do this without a phone.",
        "Ask Vetro is in beta. It's off until you turn it on in Vetro for Mac, under Settings, Ask.",
        "With the same Apple Account on both devices, turn on Alert My Phone on your Mac and Alerts From Your Macs on your iPhone or iPad. Tap an alert to reconnect and review a request.",
      ],
    },
    {
      title: "On the Mac",
      items: [
        "After the setup, Vetro can open when you sign in at the Mac, so a paired phone can connect with no click there.",
        "If you stop sharing, it stays off, also after a restart, until you start it again.",
        "The first line of the app says if a phone can connect. If not, it gives one next step.",
        "When you give Vetro its permission on macOS 27.3, choose control of all apps. With only some apps, your keys and taps do nothing in the others.",
      ],
    },
    {
      title: "Security",
      items: [
        "While the Mac is locked or a password field is open, the phone can't type or click.",
        "The app switcher hides the picture and the names of your Macs, also with App Lock off.",
        "After a change to Face ID or Touch ID, nobody can unlock the Mac with it until you pair that Mac again.",
        "If the phone locks before a Lock or Sleep from Siri, a widget or Control Center is sent, the phone sends nothing.",
        "When you remove a phone from your Tailscale network, its open connection over Tailscale ends within seconds.",
      ],
    },
    {
      title: "One plan",
      items: [
        "One plan with every function for all your Macs: $24.99 a year after 3 free days for new subscribers, or $49.99 once, in US dollars.",
        "Pair a Mac and run Connection Check before you pay.",
      ],
    },
  ],
} as const satisfies {
  readonly name: string;
  readonly advice: string;
  readonly adviceReason: string;
  readonly groups: readonly NoteGroup[];
};

export const releaseNotes: Readonly<Record<string, readonly string[]>> = {
  "1.0.0-rc.5": [
    "During a session, unlock a locked Mac from your iPhone with Face ID or Touch ID. You turn this on in Vetro for Mac, and your Mac password stays on the Mac.",
    "When a locked Mac is unlocked during a session, the picture comes back by itself.",
  ],
  "1.0.0-rc.4": [
    "Vetro has widgets for the Home Screen and the Lock Screen. Tap one to open Vetro and connect.",
    "Lock the Mac or put it to sleep from a Home Screen widget, Control Center, Siri or Shortcuts. You don't have to open its picture.",
    "Ask Siri to connect to a Mac in Vetro, or add a button for it to Control Center.",
  ],
  "1.0.0-rc.3": [
    "Swipes with three or four fingers work again on macOS 27, for example to open Mission Control.",
    "These swipes also work directly on the picture of the Mac.",
  ],
  "1.0.0-rc.2": [
    "During a session, check for a new version of Vetro for Mac and install it from your iPhone or iPad.",
    "Updates for the Mac come from a new address. If you have an older version than this one, install the newest version by hand one time.",
  ],
  "1.0.0-rc.1": [
    "When you remove a phone or tablet on the Mac, its connection ends at once. It can't connect again without a new pairing.",
    "With App Lock on, the app also starts locked after you close it. To turn App Lock off, you need Face ID or Touch ID.",
    "If you take away the Accessibility permission on the Mac during a session, the phone can only watch from that moment.",
  ],
  "1.0.0-beta.5": [
    "The iPhone and iPad app is in nine languages.",
    "Sign in to Cloudflare in Vetro for Mac, and Vetro makes a tunnel on your own domain.",
    "On mobile data, the phone no longer waits for your home network first. You can also cancel a connection that takes too long.",
    "VoiceOver speaks the names of the controls during a session.",
  ],
  "1.0.0-beta.4": [
    "Dictate on the phone. When iOS supports your language, the phone makes the text itself, with no cloud service.",
    "Send copied text from the phone to the Mac. With clipboard sync on, text from the Mac also comes to the phone.",
    "The Mac doesn't go to sleep by itself during a session. You can lock it or put it to sleep from the phone.",
    "See how busy the Mac is. Clear caches and logs, or move an app to the Trash, after a preview.",
  ],
  "1.0.0-beta.2": [
    "Hear the sound of the Mac on the phone while Vetro is open.",
    "Send a file of up to 100 MB from the phone to the Downloads folder of the Mac.",
  ],
  "1.0.0-beta.1": [
    "The keyboard on the phone has a row of keys for brightness, music and volume.",
    "One tap hides the keyboard or trackpad and gives its space to the Mac picture.",
    "The settings of the app are in one place, with a search field.",
  ],
  "0.2.0-beta.4": [
    "Touch the Mac picture directly to click, drag and scroll.",
    "Vetro for Mac has a Settings window, and the phone has a full Mac keyboard.",
  ],
  "0.2.0-beta.3": [
    "Tailscale is built into both apps, so you can reach the Mac from other networks without the Tailscale app.",
    "Both apps have a new icon.",
  ],
  "0.2.0-beta.2": [
    "Reach the Mac through your own Cloudflare Tunnel.",
    "When a connection drops, the phone tries to connect again by itself.",
    "Switch between the monitors of the Mac, or show only one window.",
    "Vetro Display adds a virtual screen to the Mac.",
  ],
  "0.2.0-beta.1": [
    "The first public beta of Vetro for Mac. Scan a QR code, then see and control the Mac on the same network, with encryption from end to end.",
  ],
};

export type ChangelogEntry = {
  readonly version: string;
  readonly notes: readonly string[];
  readonly release: MacRelease | undefined;
};

export function changelog(releases: readonly MacRelease[]): {
  readonly nextBuilds: readonly MacRelease[];
  readonly entries: readonly ChangelogEntry[];
} {
  const newestWithText = releases.findIndex((release) => release.version in releaseNotes);
  return {
    nextBuilds: newestWithText === -1 ? releases : releases.slice(0, newestWithText),
    entries: Object.entries(releaseNotes).map(([version, notes]) => ({
      version,
      notes,
      release: releases.find((release) => release.version === version),
    })),
  };
}
