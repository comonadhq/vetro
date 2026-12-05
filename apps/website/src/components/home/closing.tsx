import { CopyCommand } from "@/components/copy-command";
import { Button } from "@/components/ui/button";
import { site } from "@/lib/site";

export function Closing() {
  return (
    <section className="border-t border-border">
      <div className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-20">
        <h2 className="max-w-xl text-3xl tracking-tight md:text-4xl">Install the host.</h2>
        <p className="mt-4 max-w-2xl text-sm leading-7 text-muted-foreground">
          Vetro Host {site.version} for macOS 26 or later. Pair it from the iPhone or iPad client in the repository.
        </p>
        <div className="mt-8 max-w-3xl">
          <CopyCommand command={site.brewCommand} />
          <div className="mt-4">
            <Button asChild>
              <a href={site.dmgUrl}>Download {site.dmgName}</a>
            </Button>
          </div>
        </div>
      </div>
    </section>
  );
}
