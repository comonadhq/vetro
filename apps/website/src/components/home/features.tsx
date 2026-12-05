import { guidePath } from "@/lib/guides";
import { site } from "@/lib/site";

const features = [
  {
    title: "Trackpad and a Mac keyboard",
    body: "Drive the Mac with an on-screen trackpad, or with a Mac keyboard layout on the phone or iPad. Both work in the same session.",
  },
  {
    title: "A pointer that stays with your hand",
    body: "The pointer is drawn on the phone, ahead of the picture, so it stays with your hand while the screen catches up. Pinch to zoom, or step from 1× to 8×.",
  },
  {
    title: "Pick a display, or follow one window",
    body: "Choose which attached display the session shows. You can also follow a single window. If that window moves, resizes, or closes, or the switch fails, the Mac lets go of the click instead of hitting whatever is underneath. When you switch display, input closes first, then opens on the new screen.",
  },
  {
    title: "A Mac with no screen",
    body: "If the Mac has no screen attached, it can open a sharp virtual display sized to the phone or iPad, with a 16:10 Retina mode. If that option is not available, it stays on a physical display.",
  },
  {
    title: "Face ID on the phone or iPad",
    body: "You can lock Vetro for iPhone and iPad with Face ID, so the desktop stays hidden until you unlock it.",
  },
  {
    title: "Watch without controlling",
    body: "View-only keeps the picture and rejects input. If Accessibility permission is missing on the Mac, view-only is forced.",
  },
] as const;

export function Features() {
  return (
    <section className="border-b border-border" id="what-it-can-do">
      <div className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-20">
        <p className="font-mono text-xs text-muted-foreground">What this beta can do</p>
        <h2 className="mt-3 max-w-xl text-3xl tracking-tight md:text-4xl">See the screen. Control the Mac.</h2>
        <p className="mt-4 max-w-2xl text-base leading-7 text-muted-foreground">
          Version {site.version} is the public pre-release. This is what that build can do. Updates arrive through a
          signed Sparkle feed, and tagged releases are notarised.
        </p>
        <p className="mt-4 text-base leading-7">
          <a className="underline underline-offset-4" href={guidePath("vetro-display-and-windows")}>
            Displays, windows, and a Mac with no screen
          </a>
        </p>
      </div>
      <ul className="mx-auto grid max-w-6xl border-t border-border sm:grid-cols-2">
        {features.map((feature) => (
          <li
            className="border-b border-border px-4 py-8 last:border-b-0 sm:[&:nth-child(odd)]:border-r sm:[&:nth-last-child(-n+2)]:border-b-0 md:px-6"
            key={feature.title}
          >
            <h3 className="text-base font-medium">{feature.title}</h3>
            <p className="mt-2 text-base leading-7 text-muted-foreground">{feature.body}</p>
          </li>
        ))}
      </ul>
    </section>
  );
}
