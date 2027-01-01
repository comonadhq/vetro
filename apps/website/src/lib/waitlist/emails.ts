import { companyDetails } from "@/lib/company";
import { site } from "@/lib/site";
import type { SetupPlate } from "@/lib/waitlist/blueprint";

export type RenderedEmail = {
  readonly subject: string;
  readonly html: string;
  readonly text: string;
};

function escapeHtml(value: string): string {
  return value
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

function assertHttpsDestination(raw: string): string {
  let parsed: URL;
  try {
    parsed = new URL(raw);
  } catch {
    throw new Error("Email link must be a valid HTTPS URL.");
  }
  if (parsed.protocol !== "https:" || parsed.username.length > 0 || parsed.password.length > 0) {
    throw new Error("Email link must use HTTPS without embedded credentials.");
  }
  return parsed.toString();
}

function renderEmailShell({
  preheader,
  eyebrow,
  heading,
  bodyHtml,
  footerNote,
}: {
  readonly preheader: string;
  readonly eyebrow: string;
  readonly heading: string;
  readonly bodyHtml: string;
  readonly footerNote: string;
}): string {
  const privacyHref = new URL("/privacy", site.url).toString();
  return `<!doctype html>
<html lang="en-GB">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>${escapeHtml(heading)}</title>
</head>
<body style="margin:0;padding:0;background:#f4f3ef;color:#16171a;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;">
  <div style="display:none;max-height:0;overflow:hidden;opacity:0;">${escapeHtml(preheader)}</div>
  <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="background:#f4f3ef;padding:32px 16px;">
    <tr>
      <td align="center">
        <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="max-width:600px;background:#ffffff;border:1px solid #dedcd5;border-radius:16px;overflow:hidden;">
          <tr>
            <td style="height:3px;background:linear-gradient(64deg,#2f6fe4 0%,#bfe4ff 52%,#ffa95e 100%);font-size:0;line-height:0;">&nbsp;</td>
          </tr>
          <tr>
            <td style="padding:28px 28px 24px 28px;">
              <p style="margin:0 0 8px 0;font-family:ui-monospace,SFMono-Regular,Menlo,Monaco,Consolas,monospace;font-size:12px;letter-spacing:0.04em;color:#5b5d64;">${escapeHtml(eyebrow)}</p>
              <h1 style="margin:0 0 16px 0;font-size:24px;line-height:1.2;letter-spacing:-0.02em;color:#16171a;">${escapeHtml(heading)}</h1>
              ${bodyHtml}
            </td>
          </tr>
          <tr>
            <td style="padding:18px 28px;border-top:1px solid #dedcd5;background:#f4f3ef;font-size:12px;line-height:1.6;color:#5b5d64;">
              <p style="margin:0 0 8px 0;">${footerNote}</p>
              <p style="margin:0;">Comonad Limited &middot; <a href="${escapeHtml(privacyHref)}" style="color:#1b46c8;text-decoration:underline;">Privacy policy</a> &middot; <a href="mailto:${escapeHtml(site.securityEmail)}" style="color:#1b46c8;text-decoration:underline;">${escapeHtml(site.securityEmail)}</a></p>
              <p style="margin:8px 0 0 0;">${escapeHtml(companyDetails)}</p>
            </td>
          </tr>
        </table>
      </td>
    </tr>
  </table>
</body>
</html>`;
}

export function renderVerificationEmail({
  verifyUrl,
  plate,
  expiresHours = 24,
}: {
  readonly verifyUrl: string;
  readonly plate: SetupPlate;
  readonly expiresHours?: number;
}): RenderedEmail {
  const safeVerifyUrl = assertHttpsDestination(verifyUrl);
  const subject = `Confirm your email for Vetro 1.0 (${plate.code})`;
  const bodyHtml = `
    <p style="margin:0 0 16px 0;font-size:15px;line-height:1.6;color:#16171a;">
      Confirm your email address to join the Vetro 1.0 App Store release list and receive your saved setup guide <strong>${escapeHtml(plate.code)}</strong>.
    </p>
    <p style="margin:0 0 20px 0;font-size:14px;line-height:1.6;color:#5b5d64;">
      ${escapeHtml(plate.title)} &mdash; ${escapeHtml(plate.subtitle)}
    </p>
    <table role="presentation" cellspacing="0" cellpadding="0" style="margin:0 0 20px 0;">
      <tr>
        <td style="border-radius:10px;background:#2f6fe4;">
          <a href="${escapeHtml(safeVerifyUrl)}" style="display:inline-block;padding:13px 22px;font-size:15px;font-weight:600;color:#ffffff;text-decoration:none;">Confirm email &amp; get my guide</a>
        </td>
      </tr>
    </table>
    <p style="margin:0 0 8px 0;font-size:13px;line-height:1.5;color:#5b5d64;">
      This link stays valid for ${expiresHours} hours and adds you to our release contact list only after you confirm on the next page.
    </p>
    <p style="margin:0;font-size:12px;line-height:1.5;color:#5b5d64;word-break:break-all;">
      Or open: <a href="${escapeHtml(safeVerifyUrl)}" style="color:#1b46c8;">${escapeHtml(safeVerifyUrl)}</a>
    </p>
  `;

  const text = [
    `Confirm your email for Vetro 1.0 (${plate.code})`,
    "",
    `Confirm your email address to join the Vetro 1.0 App Store release list and receive your saved setup guide (${plate.code}: ${plate.title}).`,
    "",
    `Open this link (valid for ${expiresHours} hours):`,
    safeVerifyUrl,
    "",
    "You are not added to our release contact list until you confirm on that page.",
    "If you did not request this email, you can safely ignore it.",
    "",
    `Comonad Limited — ${new URL("/privacy", site.url).toString()}`,
    companyDetails,
  ].join("\n");

  return {
    subject,
    html: renderEmailShell({
      preheader: `Confirm your email to receive Vetro setup guide ${plate.code} and the v1.0 release notice.`,
      eyebrow: `Vetro 1.0 release list · ${plate.code}`,
      heading: "Confirm your email address",
      bodyHtml,
      footerNote: "If you did not ask to join the Vetro release list, ignore this email and you will not be added to our contact list.",
    }),
    text,
  };
}

export function renderWelcomePlateEmail({
  plate,
  downloadUrl = new URL(site.downloadPath, site.url).toString(),
}: {
  readonly plate: SetupPlate;
  readonly downloadUrl?: string;
}): RenderedEmail {
  const safeDownloadUrl = assertHttpsDestination(downloadUrl);
  const subject = `Your Vetro setup guide (${plate.code}) — you're on the v1.0 release list`;
  const routesHtml = plate.routeOrder
    .map(
      (hop) => `
      <tr>
        <td style="padding:8px 10px;border-bottom:1px solid #dedcd5;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:12px;color:#5b5d64;">0${hop.order}</td>
        <td style="padding:8px 10px;border-bottom:1px solid #dedcd5;font-size:13px;font-weight:600;color:#16171a;">${escapeHtml(hop.label)}</td>
        <td style="padding:8px 10px;border-bottom:1px solid #dedcd5;font-size:12px;color:#5b5d64;">${escapeHtml(hop.transport)}</td>
        <td style="padding:8px 10px;border-bottom:1px solid #dedcd5;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:11px;color:${hop.active ? "#1b46c8" : "#5b5d64"};">${hop.active ? "In your guide" : "Not selected"}</td>
      </tr>`,
    )
    .join("");

  const permissionsHtml = plate.permissions
    .map(
      (perm) => `
      <li style="margin:0 0 8px 0;font-size:13px;line-height:1.5;color:#16171a;">
        <strong>${escapeHtml(perm.name)}</strong> <span style="color:#5b5d64;">(${escapeHtml(perm.required)})</span>: ${escapeHtml(perm.reason)}
      </li>`,
    )
    .join("");

  const stepsHtml = plate.steps
    .map(
      (step) => `
      <div style="margin:0 0 14px 0;padding:12px 14px;border:1px solid #dedcd5;border-radius:10px;background:#f4f3ef;">
        <p style="margin:0 0 4px 0;font-size:14px;font-weight:600;color:#16171a;">${step.number}. ${escapeHtml(step.title)}</p>
        <p style="margin:0;font-size:13px;line-height:1.55;color:#5b5d64;">${escapeHtml(step.detail)}</p>
        ${step.command ? `<pre style="margin:8px 0 0 0;padding:8px 10px;border-radius:6px;background:#0c0d10;color:#f4f3f0;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:12px;overflow-x:auto;">${escapeHtml(step.command)}</pre>` : ""}
      </div>`,
    )
    .join("");

  const bodyHtml = `
    <p style="margin:0 0 14px 0;font-size:15px;line-height:1.6;color:#16171a;">
      You&rsquo;re confirmed for the <strong>Vetro 1.0</strong> App Store release list. We&rsquo;ll email you when <strong>${escapeHtml(site.appStoreName)}</strong> launches for iPhone and iPad.
    </p>
    <p style="margin:0 0 18px 0;font-size:13px;line-height:1.6;color:#5b5d64;">
      ${escapeHtml(plate.releaseLabel)} &middot; ${escapeHtml(plate.requirementsLabel)} &middot; ${escapeHtml(plate.routerPorts)} &middot; ${escapeHtml(plate.accountNeeded)}
    </p>
    <h2 style="margin:20px 0 8px 0;font-size:13px;letter-spacing:0.04em;text-transform:uppercase;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;color:#5b5d64;">Connection routes</h2>
    <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="border:1px solid #dedcd5;border-radius:10px;border-collapse:separate;margin:0 0 18px 0;">
      ${routesHtml}
    </table>
    <h2 style="margin:20px 0 8px 0;font-size:13px;letter-spacing:0.04em;text-transform:uppercase;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;color:#5b5d64;">macOS permissions</h2>
    <ul style="margin:0 0 18px 0;padding-left:18px;">${permissionsHtml}</ul>
    <h2 style="margin:20px 0 10px 0;font-size:13px;letter-spacing:0.04em;text-transform:uppercase;font-family:ui-monospace,SFMono-Regular,Menlo,monospace;color:#5b5d64;">Setup steps</h2>
    ${stepsHtml}
    <div style="margin:18px 0 20px 0;padding:12px 14px;border-left:3px solid #b9500f;background:#f4f3ef;border-radius:6px;">
      <p style="margin:0;font-size:13px;line-height:1.55;color:#16171a;"><strong>Final check:</strong> ${escapeHtml(plate.finalCheck)}</p>
    </div>
    <p style="margin:0 0 16px 0;font-size:13px;line-height:1.6;color:#5b5d64;">
      Vetro for Mac is free to install now. Vetro for iPhone and iPad will be $24.99 a year after 3 free days for new subscribers, or $49.99 once.
    </p>
    <table role="presentation" cellspacing="0" cellpadding="0">
      <tr>
        <td style="border-radius:10px;background:#16171a;">
          <a href="${escapeHtml(safeDownloadUrl)}" style="display:inline-block;padding:12px 20px;font-size:14px;font-weight:600;color:#ffffff;text-decoration:none;">Download Vetro for Mac</a>
        </td>
      </tr>
    </table>
  `;

  const text = [
    "You're confirmed for the Vetro 1.0 App Store release list.",
    `We'll email you when ${site.appStoreName} launches for iPhone and iPad.`,
    "",
    plate.plainText,
    "",
    `Download Vetro for Mac (free): ${safeDownloadUrl}`,
    `Unsubscribe any time using the link in future release notes, or email ${site.securityEmail} to delete your contact record.`,
    companyDetails,
  ].join("\n");

  return {
    subject,
    html: renderEmailShell({
      preheader: `Saved setup guide ${plate.code}: ${plate.title}.`,
      eyebrow: `Vetro Setup Guide · ${plate.code}`,
      heading: plate.title,
      bodyHtml,
      footerNote:
        "You confirmed email updates about the Vetro 1.0 App Store release from Comonad Limited. Use the unsubscribe link in any release note to stop future emails, or email us to delete your contact record.",
    }),
    text,
  };
}
