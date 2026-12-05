import { CopyCommand } from "@/components/copy-command";
import { site } from "@/lib/site";

export function HomebrewDetails({ summary }: { readonly summary: string }) {
  return (
    <details className="mt-4 max-w-3xl">
      <summary className="cursor-pointer text-sm text-muted-foreground">{summary}</summary>
      <div className="mt-3">
        <CopyCommand command={site.brewCommand} />
      </div>
    </details>
  );
}
