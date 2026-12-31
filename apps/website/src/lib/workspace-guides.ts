import { guideScreens as screens } from "@/lib/guide-screens";
import { illustratedStep as show, type Guide } from "@/lib/guide-types";
import { text } from "@/lib/rich-text";

export const workspaceGuides: readonly Guide[] = [
  {
    slug: "mac-audio-files-and-dictation",
    title: "Play Mac audio, send photos and files or dictate",
    documentTitle: "Mac audio, file drop and dictation | Vetro",
    description: "Hear your Mac, send photos and files to Downloads, dictate and share clipboard contents from the Vetro workspace.",
    published: "2026-12-09",
    updated: "2026-12-24",
    blocks: [
      {
        kind: "answer",
        runs: [text("Open More (the ellipsis) during a session to find audio, file drop, dictation, the Shortcut Bar and clipboard controls.")],
      },
      {
        kind: "steps",
        heading: "Play audio, send photos and files",
        items: [
          show(screens.audioClipboard, "Choose More → Play Mac Audio, or turn on Mac Audio under Settings → General. Keep Vetro in the foreground to hear your Mac. Choose Mute Mac Audio to stop playback."),
          show(screens.fileDrop, "Choose More → Send File to Mac and select one file up to 2 GB. Vetro shows the time that remains. Wait for Vetro to report that the Mac saved it to Downloads."),
          [text("Open This Mac → Send Photos and select up to 20 photos and videos. Vetro sees only the items that you select. They go to Downloads one after the other, and a Live Photo arrives as a photo and a video.")],
        ],
      },
      {
        kind: "steps",
        heading: "Use dictation, shortcuts and the clipboard",
        items: [
          show(screens.dictation, "Choose More → Show Shortcut Bar. Focus a text field on your Mac, tap the microphone and allow microphone access when prompted. Speak, then tap the microphone again to stop. Vetro transcribes on your iPhone or iPad and sends the text to the focused field on the Mac."),
          [text("Tap a shortcut on the bar to send its keys to your Mac. The shortcuts can change with the app in front on the Mac.")],
          [text("Choose More → Send Clipboard to Mac to send what you copied on your iPhone or iPad. A copied PNG, JPEG or HEIC image goes too, up to 16 MB. Turn on Clipboard Sync in Settings → General to receive the text and images that you copy on the Mac while Vetro is active and unlocked. A password that its app marks as private stays on the Mac.")],
        ],
      },
      {
        kind: "limits",
        runs: [text("Sending files, photos or the clipboard to your Mac and dictation require control access. Privacy Lock pauses receiving clipboard updates.")],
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
    updated: "2026-12-24",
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
          [text("On your Mac, open Vetro → Settings → General and find When a Session Ends. Choose Lock the Mac or Sleep the Mac. Vetro waits 60 seconds after the session, so a short network loss does not lock you out. It does nothing while a person uses the Mac.")],
        ],
      },
      {
        kind: "limits",
        runs: [text("Mac Resources is available in view-only sessions. Lock Mac and Sleep Mac require control access.")],
      },
      {
        kind: "next",
        links: [
          { href: "/guides/clear-caches-and-remove-apps", label: "Free up space or move an app to Trash" },
          { href: "/guides/protect-vetro-with-privacy-lock", label: "Lock Vetro on your iPhone or iPad" },
        ],
      },
    ],
  },
  {
    slug: "clear-caches-and-remove-apps",
    title: "Free up space or remove an app from your Mac",
    documentTitle: "Free up space on your Mac or move an app to Trash | Vetro",
    description: "Review what Vetro will remove before you confirm.",
    published: "2026-12-09",
    updated: "2026-12-24",
    blocks: [
      {
        kind: "answer",
        runs: [text("Vetro lists the junk on your Mac in groups with their sizes. You choose the groups and items, and nothing goes before you confirm. App removal moves an eligible app bundle to Trash.")],
      },
      {
        kind: "steps",
        heading: "Free up space",
        items: [
          [text("With control access, open This Mac → Free Up Space. The scan starts at once and removes nothing.")],
          show(screens.cleanup, "Caches and logs, build data and package caches are on, because apps make them again. Tap a circle to turn a group on or off. Tap a group to choose single items."),
          [text("Tap Free Up and then Delete. The result shows the space that is free now. Old installers, app leftovers, other caches and large files move to the Trash.")],
        ],
      },
      {
        kind: "steps",
        heading: "Find all groups",
        items: [
          [text("On the Mac, open Vetro for Mac → Settings → Permissions and choose Open Full Disk Access. Allow it for Vetro for Mac. macOS can then close Vetro one time.")],
          [text("Without this access, Vetro cleans five groups and names the ones that it skipped.")],
        ],
      },
      {
        kind: "steps",
        heading: "Move an app to Trash",
        items: [
          show(screens.permissions, "On the Mac, open Vetro for Mac → Settings → Permissions and choose Open Privacy & Security under App Management. Allow App Management for Vetro for Mac in macOS System Settings."),
          show(screens.removeApp, "Close the app you want to remove. In your session, open This Mac → Remove App. Load the list if prompted, select the app, check the preview and choose Move to Trash."),
        ],
      },
      {
        kind: "limits",
        runs: [text("App removal leaves documents, app containers and caches in place. Your documents, photos, mail and iCloud files are never in a group that is on. Vetro for Mac keeps a local record of care actions.")],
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
    description: "Choose what Vetro hides when you leave it, and when it asks for Face ID or Touch ID.",
    published: "2026-12-09",
    updated: "2026-12-09",
    blocks: [
      {
        kind: "answer",
        runs: [text("Vetro blurs your Mac each time you leave the app. Choose Private to also unlock Vetro with Face ID or Touch ID when you come back. Strict shows a plain page and asks before each approval, password and unlock.")],
      },
      {
        kind: "steps",
        items: [
          show(screens.security, "Open Vetro → Settings → Privacy and choose Relaxed, Private or Strict."),
          show(screens.privacy, "Leave Vetro and return to it. With Private or Strict, Face ID or Touch ID starts by itself, and your Mac shows again."),
          show(screens.devices, "To remove a device's access, open Vetro for Mac → Settings → Devices. Click Revoke beside the device."),
        ],
      },
      {
        kind: "limits",
        runs: [text("The Privacy setting controls Vetro on this device. Use More → Lock Mac to lock the Mac itself. macOS still handles login, Secure Input and FileVault.")],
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
