import { ThemeScreen } from "@/components/theme-screen";
import { guideScreenPath, type GuideScreen } from "@/lib/guide-screens";

export function GuideFigure({
  screen,
  sizes = "(min-width: 768px) 320px, 90vw",
}: {
  readonly screen: GuideScreen;
  readonly sizes?: string;
}) {
  return (
    <figure className="w-full max-w-fit">
      <ThemeScreen
        alt={screen.alt}
        className="rounded-xl border border-border"
        darkSrc={guideScreenPath(screen, "dark")}
        height={screen.height}
        lightSrc={guideScreenPath(screen, "light")}
        sizes={sizes}
        width={screen.width}
      />
      <figcaption className="mt-2 text-sm leading-5 text-muted-foreground">{screen.caption}</figcaption>
    </figure>
  );
}
