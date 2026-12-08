import { IpadFrame, ThemeScreen } from "@/components/theme-screen";
import { ipadHeading, ipadSubheading, workspaceScreenNote } from "@/lib/page-copy";

export function IpadSpotlight() {
  return (
    <section className="border-b border-border py-20 md:py-28" id="ipad">
      <div className="mx-auto max-w-6xl px-4 md:px-6">
        <div className="mx-auto max-w-3xl text-center">
          <h2 className="text-3xl leading-[1.08] font-semibold tracking-tight text-balance sm:text-5xl">
            {ipadHeading}
          </h2>
          <p className="mt-2 text-xl leading-snug font-medium text-balance text-muted-foreground sm:text-2xl">
            {ipadSubheading}
          </p>
        </div>

        <div className="mx-auto mt-12 max-w-3xl">
          <IpadFrame>
            <ThemeScreen
              alt="Vetro on iPad controlling a Mac desktop showing Swift code and a terminal above the Mac keyboard"
              darkSrc="/screens/ipad-workspace-keyboard-dark.webp"
              height={1707}
              lightSrc="/screens/ipad-workspace-keyboard-light.webp"
              sizes="(min-width: 768px) 768px, 94vw"
              width={1280}
            />
          </IpadFrame>
          <p className="mt-4 text-center text-xs text-muted-foreground">{workspaceScreenNote}</p>
        </div>
      </div>
    </section>
  );
}
