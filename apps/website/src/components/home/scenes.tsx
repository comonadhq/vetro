import { AvailabilityBadge } from "@/components/availability-badge";
import { RichText } from "@/components/rich-text";
import { scenes, scenesHeading } from "@/lib/page-copy";

export function Scenes() {
  return (
    <section className="border-b border-border">
      <div className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-20">
        <h2 className="max-w-xl text-3xl tracking-tight md:text-4xl">{scenesHeading}</h2>
      </div>
      <ul className="mx-auto grid max-w-6xl border-t border-border sm:grid-cols-2">
        {scenes.map((scene) => (
          <li
            className="border-b border-border px-4 py-8 sm:[&:nth-child(odd)]:border-r md:px-6"
            key={scene.title}
          >
            <h3 className="text-xl tracking-tight">
              {scene.title}
              {scene.availability ? <AvailabilityBadge availability={scene.availability} className="ml-2" /> : null}
            </h3>
            <p className="mt-3 text-base leading-7 text-muted-foreground">
              <RichText runs={scene.body} />
            </p>
          </li>
        ))}
      </ul>
    </section>
  );
}
