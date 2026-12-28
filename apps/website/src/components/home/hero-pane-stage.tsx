import type { ReactNode } from "react";

import { HeroDuoStage } from "@/components/home/hero-duo-stage";

export function HeroPaneStage({ finePrint }: { readonly finePrint?: ReactNode } = {}) {
  return (
    <div className="mx-auto mt-3 max-w-[1040px] md:mt-5">
      <HeroDuoStage />
      <p className="mt-2.5 text-center text-xs text-muted-foreground">
        Sample Mac screens. Foldable layouts need iOS 27.1 or later; works on any iPhone or iPad.
      </p>
      {finePrint ? (
        <p className="mx-auto mt-2 max-w-[68ch] text-center text-xs leading-5 text-muted-foreground">
          {finePrint}
        </p>
      ) : null}
    </div>
  );
}
