"use client";

import { Tabs, TabsIndicator, TabsList, TabsPanel, TabsTab } from "@ui-sdk/react/tabs";

import { MacWindowFrame, ThemeScreen } from "@/components/theme-screen";
import { Reveal } from "@/components/ui/reveal";
import { macAppHeading, macAppSubheading, macAppTabs, macSharingNote } from "@/lib/page-copy";

export function MacSpotlight() {
  return (
    <section className="border-b border-border bg-surface-elevated py-14 md:py-20" id="mac-app">
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <Reveal>
          <div className="max-w-2xl">
            <p className="font-mono text-xs font-medium text-action">Vetro for Mac</p>
            <h2 className="mt-2.5 font-display text-[clamp(1.9rem,3.8vw,3.15rem)] leading-[0.98] font-semibold tracking-[-0.04em] text-balance">
              {macAppHeading}
            </h2>
            <p className="mt-3 max-w-[58ch] text-base leading-7 text-muted-foreground">{macAppSubheading}</p>
          </div>
        </Reveal>

        <Tabs className="mt-8" defaultValue={macAppTabs[0]?.id ?? ""} hiddenUntilFound>
          <TabsList
            aria-label="Vetro for Mac screens"
            className="no-scrollbar relative inline-flex max-w-full flex-nowrap items-center gap-1 overflow-x-auto rounded-xl border border-border bg-background p-1"
          >
            <TabsIndicator className="rounded-[9px] bg-foreground" />
            {macAppTabs.map((tab) => (
              <TabsTab
                className="relative z-10 h-9 shrink-0 cursor-pointer rounded-[9px] px-3.5 text-xs font-medium whitespace-nowrap text-muted-foreground transition-colors hover:text-foreground data-selected:text-background sm:px-4 sm:text-sm"
                key={tab.id}
                value={tab.id}
              >
                {tab.label}
              </TabsTab>
            ))}
          </TabsList>

          <div className="mt-7 max-w-4xl">
            {macAppTabs.map((tab) => (
              <TabsPanel key={tab.id} value={tab.id}>
                <MacWindowFrame>
                  <ThemeScreen
                    alt={tab.alt}
                    darkSrc={tab.darkSrc}
                    height={tab.height}
                    lightSrc={tab.lightSrc}
                    sizes="(min-width: 1024px) 896px, 94vw"
                    width={tab.width}
                  />
                </MacWindowFrame>
                <p className="mt-4 max-w-2xl text-sm leading-6 text-muted-foreground sm:text-base">{tab.caption}</p>
              </TabsPanel>
            ))}
          </div>
        </Tabs>

        <p className="mt-5 text-xs text-muted-foreground">Sharing indicator: {macSharingNote}</p>
      </div>
    </section>
  );
}
