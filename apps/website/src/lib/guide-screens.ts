import type { App } from "@/lib/release-copy";

export type GuideScreen = {
  readonly name: string;
  readonly width: number;
  readonly height: number;
  readonly alt: string;
  readonly caption: string;
  readonly newIn?: App;
};

function screen(name: string, width: number, height: number, alt: string, caption: string): GuideScreen {
  return { name, width, height, alt, caption };
}

function newIn(app: App, page: GuideScreen): GuideScreen {
  return { ...page, newIn: app };
}

export function guideScreenPath(screen: GuideScreen, theme: "light" | "dark"): string {
  return `/screens/${screen.name}-${theme}.webp`;
}

export const guideScreens = {
  permissions: newIn("mac", screen(
    "host-permissions", 1200, 764,
    "Permissions settings in Vetro for Mac showing Screen Recording, Accessibility and App Management",
    "Use Permissions in Vetro for Mac to check which macOS permissions are allowed.",
  )),
  hosting: newIn("mac", screen(
    "host-remote-access-signed-out", 1200, 764,
    "Mac mini in Remote Access with sharing on, above the Tailscale and Cloudflare settings",
    "Remote Access makes the Mac available for pairing and connections.",
  )),
  pairing: newIn("mac", screen(
    "host-pair-device-guide-qr", 1360, 962,
    "Pair Device window in Vetro for Mac with a QR code that opens the pairing guide",
    "Scan this example with Camera to open the guide. To pair, use Vetro to scan the code on your own Mac.",
  )),
  manualPairing: newIn("mac", screen(
    "host-pair-device-manual-redacted", 1360, 650,
    "Manual pairing in Vetro for Mac, for an iPhone or iPad with no camera",
    "Compare the 6 digits on both devices before you approve pairing.",
  )),
  devices: newIn("mac", screen(
    "host-devices", 1200, 764,
    "Devices settings in Vetro for Mac with a button to end access beside each paired device",
    "End a device's access under Devices. It must pair again to reconnect.",
  )),
  remote: newIn("mac", screen(
    "host-remote-access", 1760, 1240,
    "Remote Access settings in Vetro for Mac showing a signed-in Tailscale account and the Cloudflare controls",
    "Set up a Cloudflare Tunnel or a Quick Tunnel in Remote Access on the Mac.",
  )),
  remoteSignIn: newIn("phone", screen(
    "client-tailnet-sign-in", 750, 1631,
    "Tailscale sign-in in Vetro, with the choice to finish on Mac mini or to Sign In Here",
    "Finish the sign-in on your Mac, or choose Sign In Here on your iPhone or iPad.",
  )),
  tailscale: newIn("phone", screen(
    "client-tailscale-page", 750, 1631,
    "Tailscale settings in Vetro with the switch on, a signed-in account and paired Macs",
    "Check that Tailscale is on in Vetro and your Mac appears under Paired Macs.",
  )),
  cloudflare: screen(
    "client-cloudflare-access", 750, 1631,
    "Cloudflare Sign-In in Vetro with the Service Token fields and a Sign In with Cloudflare Access button",
    "Use the sign-in method allowed by your Cloudflare Access policy.",
  ),
  connection: newIn("phone", screen(
    "client-connection-check", 750, 1631,
    "Page in Vetro that lists each way to a Mac and how fast it answers",
    "Vetro lists each way to your Mac and lets you connect with one that works.",
  )),
  display: newIn("phone", screen(
    "client-display-focus", 750, 1631,
    "Windows sheet in Vetro with a picture for one window and one for two, the list of all windows and the displays",
    "Fill the screen with one window, show two together, or switch displays.",
  )),
  trackpad: screen(
    "client-workspace-trackpad", 750, 1631,
    "Vetro on iPhone with the trackpad below a sample Mac desktop",
    "Tap the Vetro button to change how you control the Mac.",
  ),
  keyboard: screen(
    "client-workspace-keyboard", 750, 1631,
    "Mac keys on iPhone with the globe above the Vetro button",
    "Use fn for F1–F12, system actions and media keys. The Mac desktop is an example.",
  ),
  ipad: screen(
    "ipad-workspace-keyboard", 1280, 1857,
    "Mac keys on iPad with the globe above the Vetro button",
    "The globe switches from Mac keys to the iPad keyboard when text input is available.",
  ),
  gestures: screen(
    "ipad-gesture-list", 900, 1306,
    "Gestures page in Vetro with pointer, scroll, keyboard and multi-finger Mac gestures",
    "The Gestures page lists what each touch gesture does.",
  ),
  toolbar: screen(
    "client-toolbar-editor", 750, 1631,
    "Arrange Keys page in Vetro with System, Media, F1–F12 and Modifiers tabs and a hold action for each key",
    "Use the arrows to move a key and the button with three dots to set its hold action.",
  ),
  audioClipboard: newIn("phone", screen(
    "client-workspace-mac-panel", 750, 1631,
    "This Mac in Vetro with the switches for the sound, the clipboard and the Shortcut Bar",
    "The sound and the clipboard of the Mac each have a switch in This Mac.",
  )),
  dictation: screen(
    "ipad-workspace-keyboard", 1280, 1857,
    "Mac keys on iPad with the microphone key beside the space bar",
    "Tap the microphone key to start or stop dictation. The Mac desktop is an example.",
  ),
  fileDrop: screen(
    "client-workspace-file-drop", 750, 1631,
    "Vetro workspace confirming that Field Notes.pdf was saved to Downloads on the Mac",
    "Vetro confirms when the file is saved to Downloads. The Mac desktop is an example.",
  ),
  resources: screen(
    "client-mac-resources", 750, 1631,
    "Mac Resources showing CPU load, memory, free disk space, the time since the last restart and the open apps",
    "The Mac sends a fresh reading while Mac Resources is open.",
  ),
  sleep: screen(
    "client-workspace-sleep", 750, 1631,
    "Sleep Mac confirmation in Vetro explaining that sleep ends the active session",
    "Confirm Sleep Mac to put the Mac to sleep and end your session. The Mac desktop is an example.",
  ),
  cleanup: screen(
    "client-free-up-space", 750, 1631,
    "Free Up Space showing the size that can go, the groups with their sizes and the Free Up button",
    "Choose the groups and items before you confirm.",
  ),
  removeApp: screen(
    "client-app-preview", 750, 1631,
    "Confirm App Removal showing the app bundle, the data kept on the Mac and the Move to Trash button",
    "Confirm the app and location before you move its bundle to Trash.",
  ),
  security: newIn("phone", screen(
    "client-settings-privacy", 750, 1631,
    "Privacy settings in Vetro with the levels Relaxed, Private and Strict",
    "Choose when Vetro asks for Face ID or Touch ID.",
  )),
  privacy: newIn("phone", screen(
    "client-privacy-lock", 750, 1631,
    "A blurred Vetro screen with an Unlock with Face ID button",
    "Unlock Vetro with device biometrics to see your Mac again.",
  )),
} as const;
