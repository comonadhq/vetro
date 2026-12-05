import { CopyCommand } from "@/components/copy-command";
import { site } from "@/lib/site";

export function HomebrewDetails({ showDiskNote = false }: { readonly showDiskNote?: boolean }) {
  return (
    <details className="mt-4 max-w-3xl">
      <summary className="cursor-pointer text-sm text-muted-foreground">Install with Homebrew</summary>
      <div className="mt-3">
        <CopyCommand command={site.brewCommand} />
        {showDiskNote ? <p className="mt-3 text-sm leading-7 text-muted-foreground">{site.hostDiskNote}</p> : null}
      </div>
    </details>
  );
}
