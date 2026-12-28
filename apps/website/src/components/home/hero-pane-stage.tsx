import { HeroDuoStage } from "@/components/home/hero-duo-stage";

export function HeroPaneStage() {
  return (
    <div className="mx-auto mt-4 max-w-[1040px] md:mt-6">
      <HeroDuoStage />
      <p className="mt-3 text-center text-xs text-muted-foreground">
        Sample Mac screens. Foldable layouts need iOS 27.1 or later; works on any iPhone or iPad.
      </p>
    </div>
  );
}
