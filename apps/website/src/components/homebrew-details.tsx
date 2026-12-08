"use client";

import { Collapsible, CollapsiblePanel, CollapsibleTrigger } from "@ui-sdk/react/collapsible";
import { ChevronDown } from "lucide-react";

import { CopyCommand } from "@/components/copy-command";
import { site } from "@/lib/site";

export function HomebrewDetails({ summary }: { readonly summary: string }) {
  return (
    <Collapsible className="mt-3 w-full">
      <div className="flex justify-center">
        <CollapsibleTrigger className="inline-flex cursor-pointer items-center gap-1.5 text-sm text-muted-foreground transition-colors hover:text-foreground data-open:[&>svg]:rotate-180">
          <span>{summary}</span>
          <ChevronDown aria-hidden className="size-3.5 transition-transform duration-200" />
        </CollapsibleTrigger>
      </div>
      <CollapsiblePanel hiddenUntilFound>
        <div className="mt-3">
          <CopyCommand command={site.brewCommand} />
        </div>
      </CollapsiblePanel>
    </Collapsible>
  );
}
