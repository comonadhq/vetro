export const macHardwareOptions = ["mac-mini", "macbook", "multi-mac"] as const;
export type MacHardware = (typeof macHardwareOptions)[number];

export const clientDeviceOptions = ["iphone", "ipad", "both"] as const;
export type ClientDevice = (typeof clientDeviceOptions)[number];

export const networkRouteOptions = ["tailscale", "cloudflare", "wifi"] as const;
export type NetworkRoute = (typeof networkRouteOptions)[number];

export const workflowFocusOptions = ["agents", "workspace", "care"] as const;
export type WorkflowFocus = (typeof workflowFocusOptions)[number];

export const waitlistSources = ["hero", "blueprint", "footer"] as const;
export type WaitlistSource = (typeof waitlistSources)[number];

export type PlateChoices = {
  readonly mac: MacHardware;
  readonly device: ClientDevice;
  readonly route: NetworkRoute;
  readonly workflow: WorkflowFocus;
};

export const defaultPlateChoices: PlateChoices = {
  mac: "mac-mini",
  device: "iphone",
  route: "tailscale",
  workflow: "agents",
};

export type WaitlistSubmission = {
  readonly email: string;
  readonly choices: PlateChoices;
  readonly source: WaitlistSource;
};

export type WaitlistInputError =
  | { readonly code: "invalid_payload"; readonly message: string }
  | { readonly code: "invalid_email"; readonly message: string }
  | { readonly code: "invalid_blueprint"; readonly message: string };

export type ParseEntryResult =
  | { readonly ok: true; readonly kind: "submission"; readonly submission: WaitlistSubmission }
  | { readonly ok: true; readonly kind: "decoy" }
  | { readonly ok: false; readonly error: WaitlistInputError };

const MAX_EMAIL_LENGTH = 254;
const MAX_LOCAL_LENGTH = 64;
const MIN_FILL_DURATION_MS = 800;
const CONTROL_CHAR_PATTERN = /[\u0000-\u001f\u007f]/;
const EMAIL_LOCAL_PATTERN = /^[a-z0-9.!#$%&'*+/=?^_`{|}~-]+$/i;
const DOMAIN_LABEL_PATTERN = /^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/i;

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function isOneOf<const T extends readonly string[]>(allowed: T, value: unknown): value is T[number] {
  return typeof value === "string" && (allowed as readonly string[]).includes(value);
}

export function normalizeEmail(raw: string): string | null {
  if (CONTROL_CHAR_PATTERN.test(raw)) {
    return null;
  }
  const trimmed = raw.trim().toLowerCase();
  if (trimmed.length === 0 || trimmed.length > MAX_EMAIL_LENGTH) {
    return null;
  }
  const atIndex = trimmed.indexOf("@");
  if (atIndex <= 0 || atIndex !== trimmed.lastIndexOf("@")) {
    return null;
  }
  const local = trimmed.slice(0, atIndex);
  const domain = trimmed.slice(atIndex + 1);
  if (
    local.length > MAX_LOCAL_LENGTH ||
    local.startsWith(".") ||
    local.endsWith(".") ||
    local.includes("..") ||
    !EMAIL_LOCAL_PATTERN.test(local)
  ) {
    return null;
  }
  const labels = domain.split(".");
  if (labels.length < 2 || labels.some((label) => !DOMAIN_LABEL_PATTERN.test(label))) {
    return null;
  }
  const tld = labels.at(-1) ?? "";
  if (tld.length < 2 || /^\d+$/.test(tld)) {
    return null;
  }
  return trimmed;
}

export function parsePlateChoices(raw: unknown): PlateChoices | null {
  if (raw === undefined) {
    return defaultPlateChoices;
  }
  if (!isRecord(raw)) {
    return null;
  }
  if (
    !isOneOf(macHardwareOptions, raw.mac) ||
    !isOneOf(clientDeviceOptions, raw.device) ||
    !isOneOf(networkRouteOptions, raw.route) ||
    !isOneOf(workflowFocusOptions, raw.workflow)
  ) {
    return null;
  }
  return {
    mac: raw.mac,
    device: raw.device,
    route: raw.route,
    workflow: raw.workflow,
  };
}

export function parseEntry(raw: unknown, nowMs: number = Date.now()): ParseEntryResult {
  if (!isRecord(raw)) {
    return {
      ok: false,
      error: { code: "invalid_payload", message: "Enter an email address to join the release list." },
    };
  }

  const honeypot = raw.company ?? raw.website;
  if (typeof honeypot === "string" && honeypot.trim().length > 0) {
    return { ok: true, kind: "decoy" };
  }

  if (typeof raw.startedAt === "number" && Number.isFinite(raw.startedAt)) {
    const elapsed = nowMs - raw.startedAt;
    if (elapsed >= 0 && elapsed < MIN_FILL_DURATION_MS) {
      return { ok: true, kind: "decoy" };
    }
  }

  if (typeof raw.email !== "string") {
    return {
      ok: false,
      error: { code: "invalid_email", message: "Enter a valid email address." },
    };
  }
  const email = normalizeEmail(raw.email);
  if (email === null) {
    return {
      ok: false,
      error: { code: "invalid_email", message: "Enter a valid email address." },
    };
  }

  const choices = parsePlateChoices(raw.choices);
  if (choices === null) {
    return {
      ok: false,
      error: { code: "invalid_blueprint", message: "Choose valid setup plate options." },
    };
  }

  const source = raw.source === undefined ? "hero" : raw.source;
  if (!isOneOf(waitlistSources, source)) {
    return {
      ok: false,
      error: { code: "invalid_payload", message: "Waitlist source is not recognised." },
    };
  }

  return {
    ok: true,
    kind: "submission",
    submission: { email, choices, source },
  };
}
