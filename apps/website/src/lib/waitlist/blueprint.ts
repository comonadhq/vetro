import type { MacRelease } from "@/lib/mac-release";
import { fact, releaseText, since27 } from "@/lib/release-copy";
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
  agents: "coding agent approvals & Commands",
  workspace: "Pointer, Touch & Vetro Display",
  care: "Mac Care, Widgets & biometric unlock",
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
      transport: "Direct QUIC",
      encryption,
      active: true,
    },
    {
      order: 2,
      label: "Tailscale inside Vetro",
      transport: "Direct QUIC (no Tailscale app)",
      encryption,
      active: route === "tailscale",
    },
    {
      order: 3,
      label: "Your Cloudflare Tunnel",
      transport: "Dual-WSS (/control + /media)",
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
      name: "Accessibility (all apps)",
      required: "Required",
      reason: "Sends clicks, typing, Pointer and Touch gestures, Menu Commands, and exact-name Ask.",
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
        reason: "Moves an app to the Trash after you review the Care Preview.",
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
    since27(
      "Confirm the short setup in Vetro for Mac, then grant Screen Recording, Accessibility, and Local Network.",
      "Grant Screen Recording, Accessibility, and Local Network in Vetro for Mac, then click Start Hosting.",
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
      title: "Turn on Vetro Display for headless use",
      detail:
        "No display dongle needed. Enable Vetro Display to create a Retina virtual screen shaped to your " +
        `${deviceTitles[choices.device]}, and arrange One, Two, or All Windows without changing your desk layout.`,
    });
  }

  if (choices.route === "tailscale") {
    rawSteps.push({
      title: "Sign in to Tailscale inside Vetro",
      detail:
        "Open Settings, then Remote Access in Vetro for Mac and choose Sign In Here to sign in to Tailscale. Sign in to the same account on your " +
        `${deviceTitles[choices.device]}. Neither device needs the Tailscale app.`,
    });
  } else if (choices.route === "cloudflare") {
    rawSteps.push({
      title: "Attach your Cloudflare Named Tunnel",
      detail:
        "Sign in to Cloudflare in Vetro for Mac or enable a temporary Quick Tunnel. Control and video run on separate Dual-WSS lanes so clicks never queue behind frames.",
    });
  } else {
    rawSteps.push({
      title: "Stay direct on your local Wi-Fi",
      detail:
        "Vetro discovers your Mac automatically over Bonjour and connects over Direct QUIC with zero router port forwarding.",
    });
  }

  if (choices.workflow === "agents") {
    rawSteps.push({
      title: "Enable Claude Code command approvals",
      detail:
        "In Vetro for Mac Settings, enable the official Claude Code PermissionRequest hook. Review the exact command and folder on your phone, scroll to the end, and approve once with fresh Face ID or Touch ID. No answer in two minutes denies the command.",
    });
  } else if (choices.workflow === "care") {
    rawSteps.push({
      title: "Add Widgets, Lock, Sleep, and opt-in Unlock",
      detail:
        "Add Home Screen or Lock Screen widgets for Mac health, Lock, and Sleep. Turn on Remote Unlock at the Mac if you want fresh Face ID approval on a paired iPhone to unlock the Lock Screen while keeping your password in the Mac Keychain.",
    });
  } else {
    rawSteps.push({
      title: "Switch between Pointer and Touch edge to edge",
      detail:
        "Use Pointer for the reactive dot-matrix trackpad (Space turns copper as the mouse button while your other thumb moves) or Touch for direct one-finger scrolling and dragging. Search any front app Menu Command in Commands.",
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
      ? "Run Connection Check in Vetro before you start the trial, then send one test approval from Vetro for Mac Settings to confirm Face ID and audit logging."
      : "Run Connection Check and Input Check in Vetro before you start the 3-day yearly trial ($24.99 a year, or $49.99 once).";

  const lines = [
    `VETRO SETUP BLUEPRINT // ${code}`,
    `${title}`,
    `${subtitle}`,
    `Release: ${releaseLabel}`,
    `Requirements: ${requirementsLabel}`,
    `Security: Noise_IK on Apple CryptoKit | 0 router ports | No Vetro account`,
    "",
    "FAILOVER ROUTE ORDER",
    ...routeOrder.map(
      (hop) => `  ${hop.order}. [${hop.active ? "ON " : "OFF"}] ${hop.label} — ${hop.transport} (${hop.encryption})`,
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
