"use client";

import { Tabs, TabsIndicator, TabsList, TabsPanel, TabsTab } from "@ui-sdk/react/tabs";

import { MacWindowFrame, ThemeScreen } from "@/components/theme-screen";
import { macAppHeading, macAppSubheading, macAppTabs, macSharingNote } from "@/lib/page-copy";

export function MacSpotlight() {
  return (
    <section className="border-b border-border bg-surface/60 py-16 md:py-24" id="mac-app">
      <div className="mx-auto max-w-6xl px-4 md:px-6">
        <div className="mx-auto max-w-2xl text-center">
          <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">Vetro for Mac</p>
          <h2 className="mt-3 text-3xl leading-[1.08] font-semibold tracking-tight text-balance sm:text-5xl">
            {macAppHeading}
          </h2>
          <p className="mt-3 text-base leading-7 text-muted-foreground sm:text-lg">{macAppSubheading}</p>
        </div>

        <Tabs className="mt-9" defaultValue={macAppTabs[0]?.id ?? ""} hiddenUntilFound>
          <div className="flex justify-center">
            <TabsList
              aria-label="Vetro for Mac screens"
              className="no-scrollbar relative inline-flex max-w-full flex-nowrap items-center gap-1 overflow-x-auto rounded-full border border-border bg-surface-elevated p-1"
            >
              <TabsIndicator className="rounded-full bg-foreground" />
              {macAppTabs.map((tab) => (
                <TabsTab
                  className="relative z-10 h-9 shrink-0 cursor-pointer rounded-full px-3 text-xs font-medium whitespace-nowrap text-muted-foreground transition-colors hover:text-foreground data-selected:text-background sm:px-4 sm:text-sm"
                  key={tab.id}
                  value={tab.id}
                >
                  {tab.label}
                </TabsTab>
              ))}
            </TabsList>
          </div>

          <div className="mx-auto mt-8 max-w-4xl">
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
                <p className="mx-auto mt-4 max-w-2xl text-center text-sm leading-6 text-muted-foreground sm:text-base">
                  {tab.caption}
                </p>
              </TabsPanel>
            ))}
          </div>
        </Tabs>
        <p className="mx-auto mt-8 max-w-2xl text-center text-sm leading-6 text-muted-foreground sm:text-base">
          Sharing indicator. {macSharingNote}
        </p>
      </div>
    </section>
  );
}
