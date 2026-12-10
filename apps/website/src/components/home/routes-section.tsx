import { RichText } from "@/components/rich-text";
import { PhoneFrame, ThemeScreen } from "@/components/theme-screen";
import { routeCards, routeScreens, routesClosing, routesHeading, routesLead } from "@/lib/page-copy";

export function RoutesSection() {
  return (
    <section className="border-b border-border bg-surface/50" id="routes">
      <div className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-24">
        <div className="max-w-3xl">
          <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">Routes</p>
          <h2 className="mt-3 text-3xl leading-[1.08] font-semibold tracking-tight text-balance sm:text-5xl">
            {routesHeading}
          </h2>
          <p className="mt-4 text-base leading-7 text-muted-foreground sm:text-lg">{routesLead}</p>
        </div>
        <ul className="mt-10 grid gap-4 lg:grid-cols-3">
          {routeCards.map((card) => (
            <li className="rounded-3xl border border-border bg-surface p-6 sm:p-8" key={card.title}>
              <h3 className="text-xl leading-snug font-semibold tracking-tight text-balance">{card.title}</h3>
              <p className="mt-3 text-sm leading-6 text-muted-foreground sm:text-base sm:leading-7">
                <RichText runs={card.body} />
              </p>
            </li>
          ))}
        </ul>
        <ul className="mt-10 grid items-start justify-center gap-8 sm:grid-cols-2">
          {routeScreens.map((screen) => (
            <li className="mx-auto w-full max-w-[16rem]" key={screen.id}>
              <PhoneFrame className="w-full">
                <ThemeScreen
                  alt={screen.alt}
                  darkSrc={screen.darkSrc}
                  height={screen.height}
                  lightSrc={screen.lightSrc}
                  sizes="256px"
                  width={screen.width}
                />
              </PhoneFrame>
              <p className="mt-4 text-center text-sm leading-6 text-muted-foreground">{screen.caption}</p>
            </li>
          ))}
        </ul>
        <p className="mx-auto mt-8 max-w-3xl text-sm leading-6 text-muted-foreground sm:text-base sm:leading-7">
          {routesClosing}
        </p>
      </div>
    </section>
  );
}
