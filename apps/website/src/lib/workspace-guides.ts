import { lastVersionWithoutAssistants } from "@/lib/changelog";
import { guideScreens as screens } from "@/lib/guide-screens";
import { illustratedStep as show, type Guide } from "@/lib/guide-types";
import { whilePhoneBeta } from "@/lib/release-copy";
import { code, text } from "@/lib/rich-text";

const assistantHelper = '"/Applications/Vetro for Mac.app/Contents/Helpers/VetroAsk" --mcp';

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
        runs: [text("During a session, tap the Vetro button and open This Mac. It has the sound, photos, files, the clipboard and the Shortcut Bar. For dictation, use the microphone key of the Mac keyboard.")],
      },
      {
        kind: "steps",
        heading: "Play audio, send photos and files",
        items: [
          show(screens.audioClipboard, "During a session, open This Mac and turn on Mac Sound. Keep Vetro in the foreground to hear your Mac. Turn it off to stop playback."),
          show(screens.fileDrop, "Open This Mac → Send File and select one file up to 2 GB. Vetro shows the time that remains. Wait for Vetro to report that the Mac saved it to Downloads."),
          [text("Open This Mac → Send Photos and select up to 20 photos and videos. Vetro sees only the items that you select. They go to Downloads one after the other, and a Live Photo arrives as a photo and a video.")],
        ],
      },
      {
        kind: "steps",
        heading: "Use dictation, shortcuts and the clipboard",
        items: [
          show(screens.dictation, `Select a text field on your Mac. ${whilePhoneBeta("Show the Mac keyboard and tap its microphone key.", "Tap the microphone key of the Mac keyboard. With no keyboard open, tap the Vetro button and choose Dictation.")} Allow the microphone when your device asks. Speak, then tap Stop. Vetro transcribes on your iPhone or iPad and sends the text to the field on the Mac.`),
          [text("Tap a shortcut on the Shortcut Bar to send its keys to your Mac. If you don't see the bar, turn on Shortcut Bar in This Mac. The shortcuts can change with the app in front on the Mac.")],
          [text(`Open This Mac → ${whilePhoneBeta("Send Clipboard", "Paste to Mac")} to send what you copied on your iPhone or iPad. A copied PNG, JPEG or HEIC image goes too, up to 16 MB. Turn on ${whilePhoneBeta("Clipboard Sync", "Copy From Mac")} in This Mac to receive the text and images that you copy on the Mac while Vetro is active and unlocked. A password that its app marks as private stays on the Mac.`)],
        ],
      },
      {
        kind: "limits",
        runs: [text("Sending files, photos or the clipboard to your Mac and dictation require control access. While Vetro is locked, it receives nothing from the clipboard of the Mac.")],
      },
      {
        kind: "next",
        links: [
          { href: "/guides/use-iphone-as-mac-trackpad-and-keyboard", label: "Use the trackpad, keyboard and gestures" },
          { href: "/guides/protect-vetro-with-privacy-lock", label: "Lock Vetro with Face ID or Touch ID" },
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
        runs: [text("An active session keeps your Mac and its display from going to sleep due to inactivity. During a session, tap the Vetro button and open This Mac to check resources, lock the screen or put the Mac to sleep.")],
      },
      {
        kind: "steps",
        items: [
          show(screens.resources, `Open ${whilePhoneBeta("This Mac → Mac Resources", "This Mac → Care → Mac Resources")}. Check CPU load, memory, free disk space and uptime. A Mac with a battery also shows its charge. Vetro updates the readings every two seconds while the page is open.`),
          [text("Open This Mac → Lock Mac to lock the Mac's screen. The display can then go to sleep. To go on, unlock the Mac with its password, or from your iPhone if you turned on Unlock With iPhone.")],
          show(screens.sleep, "Open This Mac → Sleep Mac, then confirm. The Mac sleeps and the session ends. Reconnect after the Mac wakes."),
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
          [text(`With control access, open ${whilePhoneBeta("This Mac → Free Up Space", "This Mac → Care → Free Up Space")}. The scan starts at once and removes nothing.`)],
          show(screens.cleanup, "Caches and logs, build data and package caches are on, because apps make them again. Tap a circle to turn a group on or off. Tap a group to choose single items."),
          [text("Tap Free Up and then Delete. The result shows the space that is free now. Old installers, app leftovers, other caches and large files move to the Trash.")],
        ],
      },
      {
        kind: "steps",
        heading: "Find all groups",
        items: [
          [text(`On the Mac, open Vetro for Mac → Settings → Permissions and click Open Settings beside Full Disk Access. Allow it for Vetro for Mac. macOS can then close Vetro one time.`)],
          [text("Without this access, Vetro cleans five groups and names the ones that it skipped.")],
        ],
      },
      {
        kind: "steps",
        heading: "Move an app to Trash",
        items: [
          show(screens.permissions, `On the Mac, open Vetro for Mac → Settings → Permissions and click Open Settings beside App Management. Allow App Management for Vetro for Mac in macOS System Settings.`),
          show(screens.removeApp, `Close the app you want to remove. In your session, open ${whilePhoneBeta("This Mac → Remove App", "This Mac → Care → Remove App")}. Load the list if prompted, select the app, check the preview and choose Move to Trash.`),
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
    title: "Protect Vetro with Face ID or Touch ID",
    documentTitle: "Lock Vetro with Face ID or Touch ID | Vetro",
    description: "Lock Vetro with Face ID or Touch ID, and keep your Mac out of sight when you leave the app.",
    published: "2026-12-09",
    updated: "2026-12-09",
    blocks: [
      {
        kind: "answer",
        runs: [text(whilePhoneBeta("The app switcher never shows your Macs. Turn on App Lock to unlock Vetro with Face ID or Touch ID when you come back. Confirm Mac Actions sets how often Vetro asks before an approval, a password or an unlock.", "Vetro blurs your Mac each time you leave the app. Choose Private to also unlock Vetro with Face ID or Touch ID when you come back. Strict shows a plain page and asks before each approval, password and unlock."))],
      },
      {
        kind: "steps",
        items: [
          show(screens.security, whilePhoneBeta("Open Vetro → Settings → Security and turn on App Lock.", "Open Vetro → Settings → Privacy and choose Relaxed, Private or Strict.")),
          show(screens.privacy, whilePhoneBeta("Leave Vetro and return to it. Tap the unlock button and use Face ID or Touch ID, and your Mac shows again.", "Leave Vetro and return to it. With Private or Strict, Face ID or Touch ID starts by itself, and your Mac shows again.")),
          show(screens.devices, `To remove a device's access, open Vetro for Mac → Settings → Devices. Click Remove beside the device, then confirm.`),
        ],
      },
      {
        kind: "limits",
        runs: [text("This lock protects Vetro on your iPhone or iPad, not the Mac. During a session, open This Mac → Lock Mac to lock the Mac itself. macOS still handles login, Secure Input and FileVault.")],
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
  {
    slug: "connect-codex-or-opencode",
    title: "Connect Codex or OpenCode to your Mac with Vetro",
    documentTitle: "Connect Codex or OpenCode to your Mac | Vetro",
    description: "Ask Vetro, now in beta, lets a coding assistant on your Mac look at one app and propose a step. You review each request.",
    published: "2027-01-01",
    updated: "2027-01-01",
    blocks: [
      {
        kind: "answer",
        runs: [text(`Ask Vetro lets a coding assistant on the same Mac look at one app and propose a step. You review each request on the Mac, and nothing goes to the assistant before you share it. What you share can go to the AI service behind the assistant. Ask Vetro is in beta. You need a version of Vetro for Mac that is newer than ${lastVersionWithoutAssistants}.`)],
      },
      {
        kind: "steps",
        heading: "Set up Codex",
        items: [
          [text("In Vetro for Mac, open Settings → Ask and turn on Ask Vetro. It's off until you do this.")],
          [text("On the same page, find Connect an Assistant. It has the exact command for this Mac, with a Copy button. This is the best way, because the path of the app can differ. Claude Code, Cursor and Visual Studio Code also work, and the same page sets them up.")],
          [text("Run the command for Codex in Terminal. With Vetro for Mac in the Applications folder, it is "), code(`codex mcp add vetro -- ${assistantHelper}`)],
          [text("To check it, run "), code("codex mcp list"), text(". To remove Vetro from Codex later, run "), code("codex mcp remove vetro"), text(".")],
        ],
      },
      {
        kind: "steps",
        heading: "Set up OpenCode",
        items: [
          [text("You need OpenCode 2. With Ask Vetro on, copy the command for OpenCode from Connect an Assistant, and run it in Terminal. With Vetro for Mac in the Applications folder, it is "), code(`opencode mcp add --global vetro -- ${assistantHelper}`)],
          [text("To check it, run "), code("opencode mcp list"), text(". It says “vetro connected”. The first call after the start can say that there are no servers. Then run it again.")],
          [text("OpenCode has no command to remove a server. To remove Vetro later, open "), code("~/.config/opencode/opencode.json"), text(" or "), code("opencode.jsonc"), text(" in the same folder, and delete "), code("vetro"), text(" below "), code("mcp"), text(", "), code("servers"), text(".")],
        ],
      },
      {
        kind: "steps",
        heading: "Connect the assistant to one app",
        items: [
          [text("Start a new session of the assistant and ask for something in one app. For example: “Use Vetro to look at the Preview window and zoom in.”")],
          [text("Click a window of that app, in this example Preview. Open Ask Vetro from the menu bar. Click the button with three dots, then Connect an Assistant… in the menu.")],
          [text("If the assistant must do more than look, turn on Allow proposals for actions. Then click Connect to Preview. The request waits up to 2 minutes for this click.")],
          [text("Review each request on the Mac. Stay in the app while the assistant works, because the connection ends when you go to another app. This includes Terminal. If the assistant asks a question there, answer it and connect again.")],
          [text("Codex and Claude Code can ask in Terminal before each new tool. To permit the tools of Vetro from the start, use "), code("codex -c 'mcp_servers.vetro.default_tools_approval_mode=\"approve\"'"), text(" or "), code("claude --allowedTools mcp__vetro"), text(". You still review each request in Vetro on the Mac.")],
        ],
      },
      {
        kind: "limits",
        runs: [text("The connection is for one app. It ends after 1, 5 or 10 minutes, as you choose. It also ends when you go to another app, when the Mac locks, or when you click Disconnect Assistant. It never works in System Settings, or in the terminals and password apps that Vetro knows. Steps with a menu command, such as Zoom In, need an app with English menus. Approval of commands on your phone is a different function, and it works with Claude Code only.")],
      },
      {
        kind: "next",
        links: [
          { href: "/guides/install-vetro-on-mac", label: "Install Vetro on a Mac" },
          { href: "/guides/how-vetro-encryption-works", label: "How Vetro keeps a session private" },
        ],
      },
    ],
  },
];
