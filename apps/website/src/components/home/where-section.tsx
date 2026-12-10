import { RichText } from "@/components/rich-text";
import { IpadFrame, ThemeScreen } from "@/components/theme-screen";
import { whereHeading, whereItems, workspaceScreenNote } from "@/lib/page-copy";

export function WhereSection() {
  return (
    <section className="border-b border-border py-16 md:py-24" id="where">
      <div className="mx-auto max-w-6xl px-4 md:px-6">
        <h2 className="max-w-3xl text-3xl leading-[1.08] font-semibold tracking-tight text-balance sm:text-5xl">
          {whereHeading}
        </h2>
        <ul className="mt-10 grid gap-4 lg:grid-cols-3">
          {whereItems.map((item) => (
            <li className="rounded-3xl border border-border bg-surface p-6 sm:p-8" key={item.title}>
              <h3 className="text-xl leading-snug font-semibold tracking-tight text-balance">{item.title}</h3>
              <p className="mt-3 text-sm leading-6 text-muted-foreground sm:text-base sm:leading-7">
                <RichText runs={item.body} />
              </p>
            </li>
          ))}
        </ul>
        <div className="mx-auto mt-12 max-w-3xl">
          <IpadFrame>
            <ThemeScreen
              alt="Vetro on iPad showing a Mac desktop above the Mac keyboard"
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
