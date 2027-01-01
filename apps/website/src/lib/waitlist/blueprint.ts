import type { MacRelease } from "@/lib/mac-release";
import { fact, releaseText, whileMacBeta, whilePhoneBeta } from "@/lib/release-copy";
import { site } from "@/lib/site";
import type {
  ClientDevice,
  MacHardware,
  NetworkRoute,
  PlateChoices,
  WorkflowFocus,
} from "@/lib/waitlist/schema";

export type RouteHop = {
  readonly order: number;
  readonly label: string;
  readonly transport: string;
  readonly encryption: string;
  readonly active: boolean;
};

export type PermissionRow = {
  readonly name: string;
  readonly required: "Required" | "Optional";
  readonly reason: string;
};

export type PlateStep = {
  readonly number: number;
  readonly title: string;
  readonly detail: string;
  readonly command?: string;
};

export type SetupPlate = {
  readonly code: string;
  readonly title: string;
  readonly subtitle: string;
  readonly releaseLabel: string;
  readonly requirementsLabel: string;
  readonly routerPorts: "0 router ports";
  readonly accountNeeded: "No Vetro account";
  readonly choices: PlateChoices;
  readonly routeOrder: readonly RouteHop[];
  readonly permissions: readonly PermissionRow[];
  readonly steps: readonly PlateStep[];
  readonly finalCheck: string;
  readonly plainText: string;
};

const macCodes: Record<MacHardware, string> = {
  "mac-mini": "M1",
  macbook: "M2",
  "multi-mac": "M3",
};

const deviceCodes: Record<ClientDevice, string> = {
  iphone: "IP",
  ipad: "PD",
  both: "DU",
};

const routeCodes: Record<NetworkRoute, string> = {
  tailscale: "TS",
  cloudflare: "CF",
  wifi: "WL",
};

const workflowCodes: Record<WorkflowFocus, string> = {
  agents: "A1",
  workspace: "W1",
  care: "C1",
};

const macTitles: Record<MacHardware, string> = {
  "mac-mini": "Headless Mac mini or Studio",
  macbook: "MacBook at home and away",
  "multi-mac": "Multiple paired Macs",
};

const deviceTitles: Record<ClientDevice, string> = {
  iphone: "iPhone",
  ipad: "iPad",
  both: "iPhone and iPad",
};

const routeTitles: Record<NetworkRoute, string> = {
  tailscale: "Wi-Fi + built-in Tailscale",
  cloudflare: "Wi-Fi + Cloudflare Tunnel",
  wifi: "Local Wi-Fi only",
};

const workflowTitles: Record<WorkflowFocus, string> = {
  agents: "approvals, Mac voice & Commands",
  workspace: "Pointer, Touch & Vetro Display",
  care: "Care, Widgets & Unlock With iPhone",
};

export function plateCode(choices: PlateChoices): string {
  return `VB-${macCodes[choices.mac]}-${deviceCodes[choices.device]}-${routeCodes[choices.route]}-${workflowCodes[choices.workflow]}`;
}

function buildRoutes(route: NetworkRoute): readonly RouteHop[] {
  const encryption = "Noise_IK on Apple CryptoKit";
  return [
    {
      order: 1,
      label: "Local Wi-Fi",
      transport: "Direct QUIC on your network",
      encryption,
      active: true,
    },
    {
      order: 2,
      label: "Tailscale inside Vetro",
      transport: "QUIC over Tailscale, direct or relayed (no Tailscale app)",
      encryption,
      active: route === "tailscale",
    },
    {
      order: 3,
      label: "Your Cloudflare Tunnel",
      transport: "Separate /v1/ws/control & /v1/ws/media lanes",
      encryption,
      active: route === "cloudflare",
    },
  ];
}

function buildPermissions(choices: PlateChoices): readonly PermissionRow[] {
  const rows: PermissionRow[] = [
    {
      name: "Screen Recording",
      required: "Required",
      reason: "Captures your Mac display and Vetro Display frames locally with ScreenCaptureKit.",
    },
    {
      name: "Accessibility",
      required: "Required",
      reason:
        choices.workflow === "care"
          ? "Required for control (View-Only works without it). Selected-app access covers chosen apps; all-app access is needed for Unlock With iPhone."
          : "Required for control (View-Only works without it). Allow all apps. With only selected apps, clicks, typing, Menu Commands and Ask do nothing in the others.",
    },
    {
      name: "Local Network",
      required: "Required",
      reason: "Finds paired Macs over Bonjour on your Wi-Fi without opening router ports.",
    },
  ];
  if (choices.workflow === "care") {
    rows.push(
      {
        name: "App Management",
        required: "Optional",
        reason: "Moves an app to the Trash after you check its preview.",
      },
      {
        name: "Full Disk Access",
        required: "Optional",
        reason: "Scans Trash, old installers, and all ten Free Up Space groups.",
      },
    );
  }
  return rows;
}

function buildSteps(choices: PlateChoices, release: MacRelease): readonly PlateStep[] {
  const brewCommand = releaseText(fact.brewCommand, release);
  const setupMac = releaseText(
    whileMacBeta(
      "Confirm the short setup in Vetro for Mac, then allow Screen Recording, Local Network, and Accessibility for the apps you want to control.",
      "Follow the setup in Vetro for Mac. It explains Screen Recording, Accessibility, and Local Network, and it ends with a code for your phone.",
    ),
    release,
  );

  const rawSteps: Omit<PlateStep, "number">[] = [
    {
      title: "Install Vetro for Mac (free)",
      detail: setupMac,
      command: brewCommand,
    },
    choices.mac === "multi-mac"
      ? {
          title: "Pair each Mac in one scan",
          detail:
            "Scan each Mac's two-minute Pairing QR code from Vetro on your " +
            `${deviceTitles[choices.device]} to pin static X25519 keys with Noise_IKpsk2. One plan ($24.99 a year after 3 free days, or $49.99 once) covers every Mac you own.`,
        }
      : {
          title: "Pair in one scan",
          detail:
            "Scan the two-minute Pairing QR code from Vetro on your " +
            `${deviceTitles[choices.device]} to pin static X25519 keys with Noise_IKpsk2.`,
        },
  ];

  if (choices.mac === "mac-mini") {
    rawSteps.push({
      title: "Use Vetro Display with no monitor",
      detail:
        `No display dongle needed. ${releaseText(whilePhoneBeta("Turn on Vetro Display in Windows", "Open a window on the Mac, then turn on Fit to iPhone or Fit to iPad in Windows"), release)} for a Retina virtual screen shaped to your ` +
        `${deviceTitles[choices.device]}. Show one window or two (stacked on tall screens), or pick from All Windows. Vetro restores moved windows when the session ends while keeping manual changes on remaining displays.`,
    });
  }

  if (choices.route === "tailscale") {
    rawSteps.push({
      title: "Sign in to Tailscale on both devices",
      detail:
        `Open Settings → Remote Access in Vetro for Mac and click ${releaseText(whileMacBeta("Sign in to your tailnet", "Sign In to Tailscale"), release)}. On your ` +
        `${deviceTitles[choices.device]}, open Tailscale in Vetro and tap ${releaseText(whilePhoneBeta("Sign in to your tailnet", "Sign In to Tailscale"), release)} (or Sign In Here when a connected local Mac offers sign-in approval). Neither device needs the Tailscale app.`,
    });
  } else if (choices.route === "cloudflare") {
    rawSteps.push({
      title: "Attach your Cloudflare Named Tunnel",
      detail:
        "Sign in to Cloudflare in Vetro for Mac or enable a temporary Quick Tunnel. Control (/v1/ws/control) and video (/v1/ws/media) run on separate lanes so clicks do not queue behind frames.",
    });
  } else {
    rawSteps.push({
      title: "Connect directly on your local Wi-Fi",
      detail:
        "Vetro discovers your Mac automatically over Bonjour and connects over Direct QUIC on your Wi-Fi with zero router port forwarding.",
    });
  }

  if (choices.workflow === "agents") {
    rawSteps.push(
      {
        title: "Enable Claude Code command approvals",
        detail:
          "In Vetro for Mac, open Settings → Approvals, click Set Up beside Commands of Claude Code, then Turn On. While your session is connected, review each Bash command and folder on your phone, scroll to the end, and approve it with Face ID or Touch ID. No answer in two minutes denies the command.",
      },
      {
        title: "Turn on Ask Vetro and Mac voice (beta)",
        detail:
          `${releaseText(whileMacBeta("Turn on Find a Step on the Screen in Settings → Approvals", "Turn on Ask Vetro in Settings → Ask"), release)}, then open Ask Vetro on This Mac in the menu bar. Dictate locally with Apple Speech or optional Whisper Base (148 MB) and confirm each step with a click.`,
      },
      {
        title: "Connect Codex or OpenCode (beta)",
        detail:
          "A coding assistant on your Mac can look at one app and propose a step, and you review each request. " +
          `The commands and the version you need are in this guide: ${site.url}/guides/connect-codex-or-opencode`,
      },
    );
  } else if (choices.workflow === "care") {
    rawSteps.push({
      title: "Add Widgets, Lock, Sleep, and Unlock With iPhone",
      detail:
        `Add the dedicated Mac health widget plus Lock and Sleep controls (Lock and Sleep work without opening a session). To unlock the Lock Screen from a paired iPhone in session, turn on Settings → ${releaseText(whileMacBeta("Permissions", "Approvals"), release)} → Unlock With iPhone at the Mac with all-app Accessibility; your password stays in the local Mac Keychain.`,
    });
  } else {
    rawSteps.push({
      title: "Switch between Pointer and Touch edge to edge",
      detail:
        `Use Pointer for the reactive dot-matrix trackpad (Space turns copper as the mouse button while your other thumb moves) or Touch for direct one-finger scrolling and window dragging. Turn on ${releaseText(whilePhoneBeta("Clipboard Sync", "Copy From Mac"), release)} in This Mac for Mac-to-phone updates while active, and use ${releaseText(whilePhoneBeta("Send Clipboard", "Paste to Mac"), release)} for the other direction.`,
    });
  }

  return rawSteps.map((step, index) => ({
    number: index + 1,
    ...step,
  }));
}

export function buildPlate(choices: PlateChoices, release: MacRelease): SetupPlate {
  const code = plateCode(choices);
  const releaseLabel = releaseText(`Vetro for Mac ${fact.macRelease}`, release);
  const requirementsLabel = releaseText(`${fact.macNeeds}. ${fact.phoneNeeds}.`, release);
  const title = `${macTitles[choices.mac]} via ${routeTitles[choices.route]}`;
  const subtitle = `Tailored for ${deviceTitles[choices.device]} with ${workflowTitles[choices.workflow]}.`;
  const routeOrder = buildRoutes(choices.route);
  const permissions = buildPermissions(choices);
  const steps = buildSteps(choices, release);
  const finalCheck =
    choices.workflow === "agents"
      ? "Before you buy, open the details of your Mac in Vetro and check that a route to it works. Once you start the 3-day yearly trial (or plan) and connect with control, send a Test Request from Settings → Approvals in Vetro for Mac to verify Face ID approval."
      : "Before you buy, open the details of your Mac in Vetro and check that a route to it works. Start the 3-day yearly trial ($24.99 a year, or $49.99 once) to test full control and Input Check.";

  const lines = [
    `VETRO SETUP GUIDE // ${code}`,
    `${title}`,
    `${subtitle}`,
    `Release: ${releaseLabel}`,
    `Requirements: ${requirementsLabel}`,
    `Security: Noise_IK on Apple CryptoKit | 0 router ports | No Vetro account`,
    "",
    "CONNECTION ROUTES",
    ...routeOrder.map(
      (hop) =>
        `  ${hop.order}. [${hop.active ? "In your guide" : "Not selected"}] ${hop.label} — ${hop.transport} (${hop.encryption})`,
    ),
    "",
    "MACOS PERMISSIONS",
    ...permissions.map((perm) => `  - ${perm.name} (${perm.required}): ${perm.reason}`),
    "",
    "SETUP STEPS",
    ...steps.flatMap((step) => [
      `  ${step.number}. ${step.title}`,
      `     ${step.detail}`,
      ...(step.command ? [`     $ ${step.command}`] : []),
    ]),
    "",
    `FINAL CHECK: ${finalCheck}`,
    "",
    "Vetro for Mac is free. Vetro for iPhone and iPad: $24.99/yr after 3 free days, or $49.99 once.",
    "https://vetro.comonad.co.uk",
  ];

  return {
    code,
    title,
    subtitle,
    releaseLabel,
    requirementsLabel,
    routerPorts: "0 router ports",
    accountNeeded: "No Vetro account",
    choices,
    routeOrder,
    permissions,
    steps,
    finalCheck,
    plainText: lines.join("\n"),
  };
}
