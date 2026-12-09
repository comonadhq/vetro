import { guideScreens as screens } from "@/lib/guide-screens";
import { illustratedStep as show, type Guide } from "@/lib/guide-types";
import { text } from "@/lib/rich-text";

export const workspaceGuides: readonly Guide[] = [
  {
    slug: "mac-audio-files-and-dictation",
    title: "Play Mac audio, send a file or dictate",
    documentTitle: "Mac audio, file drop and dictation | Vetro",
    description: "Hear your Mac, send a file to Downloads, dictate and share clipboard contents from the Vetro workspace.",
    published: "2026-12-09",
    updated: "2026-12-09",
    blocks: [
      {
        kind: "answer",
        runs: [text("Open More (the ellipsis) during a session to find audio, file drop, dictation, the Shortcut Bar and clipboard controls.")],
      },
      {
        kind: "steps",
        heading: "Play audio and send a file",
        items: [
          show(screens.audioClipboard, "Choose More → Play Mac Audio, or turn on Mac Audio under Settings → General. Keep Vetro in the foreground to hear your Mac. Choose Mute Mac Audio to stop playback."),
          show(screens.fileDrop, "Choose More → Send File to Mac and select one file up to 100 MB. Wait for Vetro to report that the Mac saved it to Downloads."),
        ],
      },
      {
        kind: "steps",
        heading: "Use dictation, shortcuts and the clipboard",
        items: [
          show(screens.dictation, "Choose More → Show Shortcut Bar. Focus a text field on your Mac, tap the microphone and allow microphone access when prompted. Speak, then tap the microphone again to stop. Vetro transcribes on your iPhone or iPad and sends the text to the focused field on the Mac."),
          [text("Tap a shortcut on the bar to send its keys to your Mac. The shortcuts can change with the app in front on the Mac.")],
          [text("Choose More → Send Clipboard to Mac to send what you copied on your iPhone or iPad. Turn on Clipboard Sync in Settings → General to receive Mac clipboard copies while Vetro is active and unlocked.")],
        ],
      },
      {
        kind: "limits",
        runs: [text("File drop, dictation and sending the clipboard to your Mac require control access. Privacy Lock pauses receiving clipboard updates.")],
      },
      {
        kind: "next",
        links: [
          { href: "/guides/use-iphone-as-mac-trackpad-and-keyboard", label: "Use the trackpad, keyboard and gestures" },
          { href: "/guides/protect-vetro-with-privacy-lock", label: "Set up Privacy Lock" },
        ],
      },
    ],
  },
  {
    slug: "mac-power-and-resources",
    title: "Check resources, lock your Mac or put it to sleep",
    documentTitle: "Mac resources, lock and sleep | Vetro",
    description: "See live CPU, memory and disk use from your iPhone or iPad.",
    published: "2026-12-09",
    updated: "2026-12-09",
    blocks: [
      {
        kind: "answer",
        runs: [text("An active session keeps your Mac and its display from going to sleep due to inactivity. Use More to check resources, lock the screen or put the Mac to sleep.")],
      },
      {
        kind: "steps",
        items: [
          show(screens.resources, "Open More → Mac Resources. Check CPU load, memory, free disk space and uptime. A Mac with a battery also shows its charge. Vetro updates the readings every two seconds while the panel is open."),
          [text("Choose More → Lock Mac to lock the Mac's screen. The display can then go to sleep. Unlock the Mac normally before resuming control.")],
          show(screens.sleep, "Choose More → Sleep Mac, then confirm. The Mac sleeps and the session ends. Reconnect after the Mac wakes."),
        ],
      },
      {
        kind: "limits",
        runs: [text("Mac Resources is available in view-only sessions. Lock Mac and Sleep Mac require control access.")],
      },
      {
        kind: "next",
        links: [
          { href: "/guides/clear-caches-and-remove-apps", label: "Clear caches or move an app to Trash" },
          { href: "/guides/protect-vetro-with-privacy-lock", label: "Lock Vetro on your iPhone or iPad" },
        ],
      },
    ],
  },
  {
    slug: "clear-caches-and-remove-apps",
    title: "Clear caches or remove an app from your Mac",
    documentTitle: "Clear Mac caches or move an app to Trash | Vetro",
    description: "Review what Vetro will remove before you confirm.",
    published: "2026-12-09",
    updated: "2026-12-09",
    blocks: [
      {
        kind: "answer",
        runs: [text("Vetro shows what will be removed before you confirm. Cache cleanup clears eligible files in your user Caches and Logs folders. App removal moves an eligible app bundle to Trash.")],
      },
      {
        kind: "steps",
        heading: "Clear caches and logs",
        items: [
          [text("With control access, open More → Clear Caches and choose Scan Caches & Logs.")],
          show(screens.cleanup, "Review the file paths, sizes, total and any skipped paths. Choose Remove Files to clear the listed files, or Cancel to close the preview."),
        ],
      },
      {
        kind: "steps",
        heading: "Move an app to Trash",
        items: [
          show(screens.permissions, "On the Mac, open Vetro for Mac → Settings → Permissions and choose Open Privacy & Security under App Management. Allow App Management for Vetro for Mac in macOS System Settings."),
          show(screens.removeApp, "Close the app you want to remove. In your session, open More → Remove App. Load the list if prompted, select the app, check the preview and choose Move to Trash."),
        ],
      },
      {
        kind: "limits",
        runs: [text("App removal leaves documents, app containers and caches in place. Vetro for Mac keeps a local record of care actions.")],
      },
      {
        kind: "next",
        links: [{ href: "/guides/mac-power-and-resources", label: "Check Mac Resources" }],
      },
    ],
  },
  {
    slug: "protect-vetro-with-privacy-lock",
    title: "Protect Vetro with Privacy Lock",
    documentTitle: "Set up Privacy Lock on iPhone or iPad | Vetro",
    description: "Use Face ID or Touch ID to hide your Mac preview when you leave Vetro.",
    published: "2026-12-09",
    updated: "2026-12-09",
    blocks: [
      {
        kind: "answer",
        runs: [text("Privacy Lock protects the Vetro app on your iPhone or iPad. It hides the Mac preview in the App Switcher and asks you to unlock Vetro when you return.")],
      },
      {
        kind: "steps",
        items: [
          show(screens.security, "Open Vetro → Settings → Security and turn on Face ID Lock or Touch ID Lock, depending on your device."),
          show(screens.privacy, "Leave Vetro and return to it. Use the unlock button and authenticate to show your Mac again."),
          show(screens.devices, "To remove a device's access, open Vetro for Mac → Settings → Devices. Click Revoke beside the device."),
        ],
      },
      {
        kind: "limits",
        runs: [text("Privacy Lock controls access to Vetro on this device. Use More → Lock Mac to lock the Mac itself. macOS still handles login, Secure Input and FileVault.")],
      },
      {
        kind: "next",
        links: [
          { href: "/guides/how-vetro-encryption-works", label: "Read how Vetro encrypts a session" },
          { href: "/guides/mac-power-and-resources", label: "Lock your Mac remotely" },
        ],
      },
    ],
  },
];
