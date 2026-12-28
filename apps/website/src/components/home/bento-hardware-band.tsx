import { Gamepad2, HardDrive, KeyRound, Monitor, Shield } from "lucide-react";

import { MacSpotlight } from "@/components/home/mac-spotlight";
import { Showcase } from "@/components/home/showcase";

const BENTO_CELLS = [
  {
    icon: Monitor,
    eyebrow: "Headless Macs",
    title: "Vetro Display & Window Arrangement.",
    body: "Give a monitor-free Mac mini a Retina virtual screen shaped to your iPhone, iPad, or foldable. Fill the view with One window, show Two side by side, or Bring Here — your Mac layout returns when the session ends.",
    span: "lg:col-span-2",
  },
  {
    icon: HardDrive,
    eyebrow: "Mac Care",
    title: "Inspect health & free disk space.",
    body: "Watch CPU, memory, free disk space, uptime, battery, and open apps. Free Up Space scans ten groups and shows a Care Preview before clearing caches or moving an app to Trash.",
    span: "lg:col-span-1",
  },
  {
    icon: KeyRound,
    eyebrow: "Widgets, Siri & Unlock",
    title: "Lock, sleep, or unlock with Face ID.",
    body: "Use Home Screen widgets, Control Center, and Siri Shortcuts to connect, check Mac health, or lock and sleep without opening a session. Turn on opt-in biometric Lock Screen unlock at the Mac while your password stays in the local Mac Keychain.",
    span: "lg:col-span-1",
  },
  {
    icon: Gamepad2,
    eyebrow: "Every input device",
    title: "Pencil, gamepad, dictation & 2 GB drop.",
    body: "Draw with Apple Pencil, plug in a physical keyboard or mouse, or use gamepad controls. Dictate on device in two switchable languages, hear Mac audio in the foreground, sync text and images on the clipboard, and send up to 2 GB files or photos to Downloads.",
    span: "lg:col-span-2",
  },
  {
    icon: Shield,
    eyebrow: "Visible & revocable",
    title: "App Lock, VoiceOver & nine languages.",
    body: "App Lock hides your Mac behind Face ID, the app switcher redacts previews automatically, the Mac shows a persistent sharing badge, View-Only drops input on demand, and revoking a device closes its session at once.",
    span: "lg:col-span-3",
  },
] as const;

export function BentoHardwareBand() {
  return (
    <div className="bg-background">
      <section className="border-b border-border py-20 md:py-36" id="features">
        <div className="mx-auto max-w-[1200px] px-4 md:px-6">
          <div className="max-w-2xl">
            <p className="font-mono text-xs font-medium text-action">Built for Apple silicon &amp; iOS</p>
            <h2 className="mt-3 font-display text-[clamp(2.25rem,5vw,4.5rem)] leading-[0.94] font-semibold tracking-[-0.045em] text-balance">
              Everything your Mac does, sized to your hand.
            </h2>
          </div>

          <div className="mt-12 grid gap-px overflow-hidden rounded-[20px] border border-border bg-border lg:grid-cols-3">
            {BENTO_CELLS.map((cell) => {
              const Icon = cell.icon;
              return (
                <article
                  className={`flex flex-col justify-between bg-surface-elevated p-6 sm:p-8 ${cell.span}`}
                  key={cell.title}
                >
                  <div>
                    <div className="flex items-center justify-between gap-3">
                      <span className="font-mono text-xs font-medium text-muted-foreground">{cell.eyebrow}</span>
                      <Icon aria-hidden className="size-4 text-action" />
                    </div>
                    <h3 className="mt-4 text-2xl leading-tight font-semibold tracking-[-0.02em] text-balance">
                      {cell.title}
                    </h3>
                    <p className="mt-3 max-w-[60ch] text-base leading-7 text-muted-foreground">{cell.body}</p>
                  </div>
                </article>
              );
            })}
          </div>
        </div>
      </section>

      <Showcase />
      <MacSpotlight />
    </div>
  );
}
