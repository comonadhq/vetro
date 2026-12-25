export type GuideScreen = {
  readonly name: string;
  readonly width: number;
  readonly height: number;
  readonly alt: string;
  readonly caption: string;
};

function screen(name: string, width: number, height: number, alt: string, caption: string): GuideScreen {
  return { name, width, height, alt, caption };
}

export function guideScreenPath(screen: GuideScreen, theme: "light" | "dark"): string {
  return `/screens/${screen.name}-${theme}.webp`;
}

export const guideScreens = {
  permissions: screen(
    "host-permissions", 1200, 764,
    "Permissions settings in Vetro for Mac showing Screen Recording, Accessibility and App Management",
    "Use Permissions in Vetro for Mac to check which macOS permissions are allowed.",
  ),
  hosting: screen(
    "host-remote-access-signed-out", 1200, 764,
    "Studio Mac in Remote Access with the Start Hosting button above the Tailscale and Cloudflare sections",
    "Start Hosting makes the Mac available for pairing and connections.",
  ),
  pairing: screen(
    "host-pair-device-guide-qr", 920, 1188,
    "Pair Device window in Vetro for Mac with a QR code that opens the pairing guide",
    "Scan this example with Camera to open the guide. To pair, use Vetro to scan the code on your own Mac.",
  ),
  manualPairing: screen(
    "host-pair-device-manual-redacted", 920, 892,
    "Manual pairing in Vetro for Mac with the address, keys and confirmation code hidden",
    "Compare the codes on your own devices before you approve pairing. The screenshot hides the pairing details.",
  ),
  devices: screen(
    "host-devices", 1200, 764,
    "Devices settings in Vetro for Mac with a Revoke button beside each paired device",
    "Revoke access under Devices. The device must pair again to reconnect.",
  ),
  remote: screen(
    "host-remote-access", 1280, 1586,
    "Remote Access settings showing a signed-in tailnet, paired devices and Cloudflare controls",
    "Configure Cloudflare Tunnel and Quick Tunnel at the bottom of Remote Access.",
  ),
  remoteSignIn: screen(
    "client-tailnet-sign-in", 750, 1631,
    "Remote Access sign-in in Vetro with Approve on Studio Mac and Sign In Here options",
    "Finish sign-in on your Mac after approval, or choose Sign In Here on your iPhone or iPad.",
  ),
  tailscale: screen(
    "client-tailscale-page", 750, 1631,
    "Tailscale settings in Vetro showing Remote access on, a signed-in account and paired Macs",
    "Check that Remote access is on and your Mac appears under Paired Macs.",
  ),
  cloudflare: screen(
    "client-cloudflare-access", 750, 1631,
    "Cloudflare Access sheet with service-token fields and a Sign In with Cloudflare Access button",
    "Use the sign-in method allowed by your Cloudflare Access policy.",
  ),
  connection: screen(
    "client-connection-check", 750, 1631,
    "Connection Check showing that Local Network, Tailscale and Cloudflare Tunnel are reachable, each with a button to connect",
    "Connection Check lists each route and lets you connect on a reachable route.",
  ),
  display: screen(
    "client-display-focus", 750, 1631,
    "Windows sheet with the Vetro Display switch, three text sizes, the displays and a list of windows",
    "Switch displays, turn on Vetro Display and pick a text size, or pick an app under Focus Window.",
  ),
  trackpad: screen(
    "client-workspace-trackpad", 750, 1631,
    "Vetro workspace showing the dot-matrix trackpad and the input switch above it",
    "The input switch sits above the trackpad. The Mac desktop is an example.",
  ),
  keyboard: screen(
    "client-workspace-keyboard", 750, 1631,
    "Vetro workspace with the Mac keyboard, fn key and modifier keys",
    "Use fn to switch the top row. The Mac desktop is an example.",
  ),
  ipad: screen(
    "ipad-workspace-keyboard", 1280, 1707,
    "Vetro on iPad with the Mac keyboard below the Mac desktop",
    "Use the keyboard button to show the Mac keyboard below the desktop.",
  ),
  gestures: screen(
    "ipad-gesture-list", 900, 1200,
    "Gesture List in Vetro showing pointer, scroll and multi-finger Mac gestures",
    "Touch Gestures opens the list of gestures available on your device.",
  ),
  toolbar: screen(
    "client-toolbar-editor", 750, 1631,
    "Keyboard Toolbar editor with System, Media, F1–F12 and Modifiers tabs and hold actions",
    "Use the arrow buttons to move a key and Hold to set its press-and-hold action.",
  ),
  audioClipboard: screen(
    "client-settings-general", 750, 1631,
    "General settings in Vetro showing Mac Audio and Clipboard Sync switches",
    "Mac Audio and Clipboard Sync are separate controls in Settings → General.",
  ),
  dictation: screen(
    "ipad-workspace-dictation", 1280, 1707,
    "Vetro on iPad showing the Shortcut Bar with Stop Dictation and Send Clipboard controls",
    "Tap the microphone on the Shortcut Bar to start or stop dictation. The Mac desktop is an example.",
  ),
  fileDrop: screen(
    "client-workspace-file-drop", 750, 1631,
    "Vetro workspace confirming that Field Notes.pdf was saved to Downloads on the Mac",
    "Vetro confirms when the file is saved to Downloads. The Mac desktop is an example.",
  ),
  resources: screen(
    "client-mac-resources", 750, 1631,
    "Mac Resources showing CPU load, memory, free disk space, uptime and battery",
    "The Mac sends a fresh reading while Mac Resources is open.",
  ),
  sleep: screen(
    "client-workspace-sleep", 750, 1631,
    "Sleep Mac confirmation in Vetro explaining that sleep ends the active session",
    "Confirm Sleep Mac to put the Mac to sleep and end your session. The Mac desktop is an example.",
  ),
  cleanup: screen(
    "ipad-cleanup-preview", 900, 1200,
    "Clear Caches preview listing file paths, sizes, skipped paths and the Remove Files button",
    "Review the listed files and the space you can free before confirming.",
  ),
  removeApp: screen(
    "client-app-preview", 750, 1631,
    "Confirm App Removal showing the app bundle, the data kept on the Mac and the Move to Trash button",
    "Confirm the app and location before you move its bundle to Trash.",
  ),
  security: screen(
    "client-settings-security", 750, 1631,
    "Security settings in Vetro with Face ID Lock on and Noise IKpsk2 under Session Protection",
    "Turn on Face ID Lock in Settings → Security. Vetro uses Touch ID on supported devices.",
  ),
  privacy: screen(
    "client-privacy-lock", 750, 1631,
    "Vetro Locked screen with an Unlock with Face ID button and the desktop preview hidden",
    "Unlock Vetro with device biometrics to see your Mac again.",
  ),
} as const;
