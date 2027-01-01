"use client";

import { useState } from "react";

import { PhoneFrame, ThemeScreen, WidgetFrame } from "@/components/theme-screen";
import { Button } from "@/components/ui/button";
import { Reveal } from "@/components/ui/reveal";
import { landingScreens } from "@/lib/landing-screens";
import type { MacRelease } from "@/lib/mac-release";
import { workspaceScreenNote } from "@/lib/page-copy";
import { releaseText, whilePhoneBeta } from "@/lib/release-copy";

export function BentoHardwareBand({ release }: { readonly release: MacRelease }) {
  const [windowView, setWindowView] = useState<"one" | "two">("one");
  const [careView, setCareView] = useState<"resources" | "cleanup">("resources");
  const [panelView, setPanelView] = useState<"panel" | "photos">("panel");

  const activeWindowScreen = windowView === "one" ? landingScreens.displayFocus : landingScreens.displayFocusTwo;
  const activeCareScreen = careView === "resources" ? landingScreens.macResources : landingScreens.freeUpSpace;
  const activePanelScreen = panelView === "panel" ? landingScreens.macPanel : landingScreens.sendPhotos;

  return (
    <section className="border-b border-border bg-background py-14 md:py-20" id="features">
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <Reveal>
          <div className="max-w-2xl">
            <p className="font-mono text-xs font-medium text-action">Everything else, built in</p>
            <h2 className="mt-2.5 font-display text-[clamp(1.9rem,3.8vw,3.15rem)] leading-[0.98] font-semibold tracking-[-0.04em] text-balance">
              The rest of your Mac, close at hand.
            </h2>
            <p className="mt-3 max-w-[58ch] text-base leading-7 text-muted-foreground">
              Give a Mac mini a screen, free up space, send files and check on your Mac from the Home Screen. One plan
              covers it all.
            </p>
          </div>
        </Reveal>

        <div className="mt-9 grid gap-5 lg:grid-cols-12">
          {/* Card 1: Vetro Display & Window Arrangement (7 cols, top-aligned text) */}
          <Reveal className="lg:col-span-7">
            <article className="grid h-full gap-6 overflow-hidden rounded-[20px] border border-border bg-surface-elevated p-6 sm:grid-cols-[1.05fr_0.95fr] sm:items-start sm:p-7">
              <div>
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <p className="font-mono text-xs font-medium text-action">Vetro Display &amp; Windows</p>
                  <div className="inline-flex gap-1">
                    <Button
                      aria-pressed={windowView === "one"}
                      className="h-7 rounded-md px-2.5 text-xs"
                      onClick={() => setWindowView("one")}
                      size="sm"
                      type="button"
                      variant={windowView === "one" ? "default" : "outline"}
                    >
                      One window
                    </Button>
                    <Button
                      aria-pressed={windowView === "two"}
                      className="h-7 rounded-md px-2.5 text-xs"
                      onClick={() => setWindowView("two")}
                      size="sm"
                      type="button"
                      variant={windowView === "two" ? "default" : "outline"}
                    >
                      Two windows
                    </Button>
                  </div>
                </div>
                <h3 className="mt-2.5 text-2xl leading-tight font-semibold tracking-[-0.02em] text-balance">
                  No monitor? No problem.
                </h3>
                <p className="mt-3 text-sm leading-6 text-muted-foreground sm:text-base sm:leading-7">
                  Give your Mac a Retina virtual screen shaped to your iPhone or iPad. Show one window or two, or pick
                  from All Windows with Bring Here. Windows Vetro moved go back when you disconnect.
                </p>
              </div>
              <div className="flex justify-center">
                <PhoneFrame className="w-[13rem] sm:w-[14rem]">
                  <ThemeScreen
                    alt={activeWindowScreen.alt}
                    darkSrc={activeWindowScreen.darkSrc}
                    height={activeWindowScreen.height}
                    lightSrc={activeWindowScreen.lightSrc}
                    sizes="224px"
                    width={activeWindowScreen.width}
                  />
                </PhoneFrame>
              </div>
            </article>
          </Reveal>

          {/* Card 2: Mac Care & Cleaner (5 cols) */}
          <Reveal className="lg:col-span-5" delayMs={60}>
            <article className="flex h-full flex-col justify-between overflow-hidden rounded-[20px] border border-border bg-surface-elevated p-6 sm:p-7">
              <div>
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <p className="font-mono text-xs font-medium text-action">Care</p>
                  <div className="inline-flex gap-1">
                    <Button
                      aria-pressed={careView === "resources"}
                      className="h-7 rounded-md px-2.5 text-xs"
                      onClick={() => setCareView("resources")}
                      size="sm"
                      type="button"
                      variant={careView === "resources" ? "default" : "outline"}
                    >
                      Resources
                    </Button>
                    <Button
                      aria-pressed={careView === "cleanup"}
                      className="h-7 rounded-md px-2.5 text-xs"
                      onClick={() => setCareView("cleanup")}
                      size="sm"
                      type="button"
                      variant={careView === "cleanup" ? "default" : "outline"}
                    >
                      Free Up Space
                    </Button>
                  </div>
                </div>
                <h3 className="mt-2.5 text-2xl leading-tight font-semibold tracking-[-0.02em]">
                  See what&apos;s full. Choose what goes.
                </h3>
                <p className="mt-3 text-sm leading-6 text-muted-foreground">
                  Check CPU, memory, disk and open apps. Free Up Space scans up to ten groups, five of them with Full
                  Disk Access. You review everything first.
                </p>
              </div>
              <div className="mt-6 flex justify-center">
                <PhoneFrame className="w-[13rem]">
                  <ThemeScreen
                    alt={activeCareScreen.alt}
                    darkSrc={activeCareScreen.darkSrc}
                    height={activeCareScreen.height}
                    lightSrc={activeCareScreen.lightSrc}
                    sizes="208px"
                    width={activeCareScreen.width}
                  />
                </PhoneFrame>
              </div>
            </article>
          </Reveal>

          {/* Card 3: Widgets, Siri & Unlock With iPhone (5 cols) */}
          <Reveal className="lg:col-span-5">
            <article className="flex h-full flex-col justify-between overflow-hidden rounded-[20px] border border-border bg-surface-elevated p-6 sm:p-7">
              <div>
                <p className="font-mono text-xs font-medium text-action">Widgets &amp; Unlock</p>
                <h3 className="mt-2.5 text-2xl leading-tight font-semibold tracking-[-0.02em]">
                  Check, lock or sleep from your Home Screen.
                </h3>
                <p className="mt-3 text-sm leading-6 text-muted-foreground">
                  Lock and Sleep also work from Control Center and Siri. Turn on Unlock With iPhone at the Mac to
                  unlock it with Face ID in a session. It needs all-app Accessibility access.
                </p>
              </div>
              <div className="mt-6">
                <WidgetFrame>
                  <ThemeScreen
                    alt={landingScreens.macWidgets.alt}
                    darkSrc={landingScreens.macWidgets.darkSrc}
                    height={landingScreens.macWidgets.height}
                    lightSrc={landingScreens.macWidgets.lightSrc}
                    sizes="(min-width: 1024px) 380px, 90vw"
                    width={landingScreens.macWidgets.width}
                  />
                </WidgetFrame>
              </div>
            </article>
          </Reveal>

          {/* Card 4: This Mac, Sound, Clipboard & 2 GB Drop (7 cols) */}
          <Reveal className="lg:col-span-7" delayMs={60}>
            <article className="grid h-full gap-6 overflow-hidden rounded-[20px] border border-border bg-surface-elevated p-6 sm:grid-cols-[1.05fr_0.95fr] sm:items-start sm:p-7">
              <div>
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <p className="font-mono text-xs font-medium text-action">This Mac</p>
                  <div className="inline-flex gap-1">
                    <Button
                      aria-pressed={panelView === "panel"}
                      className="h-7 rounded-md px-2.5 text-xs"
                      onClick={() => setPanelView("panel")}
                      size="sm"
                      type="button"
                      variant={panelView === "panel" ? "default" : "outline"}
                    >
                      This Mac
                    </Button>
                    <Button
                      aria-pressed={panelView === "photos"}
                      className="h-7 rounded-md px-2.5 text-xs"
                      onClick={() => setPanelView("photos")}
                      size="sm"
                      type="button"
                      variant={panelView === "photos" ? "default" : "outline"}
                    >
                      Send Photos
                    </Button>
                  </div>
                </div>
                <h3 className="mt-2.5 text-2xl leading-tight font-semibold tracking-[-0.02em] text-balance">
                  Sound, clipboard and files up to 2 GB.
                </h3>
                <p className="mt-3 text-sm leading-6 text-muted-foreground sm:text-base sm:leading-7">
                  Hear your Mac and send photos to Downloads.{" "}
                  {releaseText(whilePhoneBeta("Clipboard Sync", "Copy From Mac"), release)} is off until you turn it on (and
                  pauses when locked or backgrounded);{" "}
                  {releaseText(whilePhoneBeta("Send Clipboard", "Paste to Mac"), release)} sends what you copied on your
                  phone. On-device dictation lives on the Mac keyboard.
                </p>
              </div>
              <div className="flex justify-center">
                <PhoneFrame className="w-[13rem] sm:w-[14rem]">
                  <ThemeScreen
                    alt={activePanelScreen.alt}
                    darkSrc={activePanelScreen.darkSrc}
                    height={activePanelScreen.height}
                    lightSrc={activePanelScreen.lightSrc}
                    sizes="224px"
                    width={activePanelScreen.width}
                  />
                </PhoneFrame>
              </div>
            </article>
          </Reveal>

          {/* Card 5: App Lock & Visible Sharing (12 cols, cropped vertically centered to show lock badge cleanly) */}
          <Reveal className="lg:col-span-12">
            <article className="grid gap-6 overflow-hidden rounded-[20px] border border-border bg-surface-elevated p-6 sm:grid-cols-[1.25fr_0.75fr] sm:items-center sm:p-8">
              <div>
                <p className="font-mono text-xs font-medium text-action">Privacy</p>
                <h3 className="mt-2.5 text-2xl leading-tight font-semibold tracking-[-0.02em] sm:text-3xl">
                  Private on your phone. Visible on your Mac.
                </h3>
                <p className="mt-3 max-w-[60ch] text-sm leading-6 text-muted-foreground sm:text-base sm:leading-7">
                  {releaseText(
                    whilePhoneBeta(
                      "App Lock hides the preview behind Face ID.",
                      "Choose Relaxed, Private or Strict in Settings. Vetro hides your Mac when you leave the app, and Private and Strict ask for Face ID each time you open it.",
                    ),
                    release,
                  )}{" "}
                  A Sharing indicator shows during every session. Use View-Only, or remove a device to end its session.
                  In nine languages.
                </p>
              </div>
              <div className="flex justify-center">
                <div className="w-[14rem] overflow-hidden rounded-[2rem] border border-foreground/15 bg-black p-[6px] shadow-[0_20px_50px_-16px_rgba(0,0,0,0.35)] ring-1 ring-white/10 dark:border-white/15">
                  <div className="aspect-[750/780] overflow-hidden rounded-[1.65rem] bg-background">
                    <ThemeScreen
                      alt={landingScreens.privacyLock.alt}
                      className="size-full object-cover object-center"
                      darkSrc={landingScreens.privacyLock.darkSrc}
                      height={landingScreens.privacyLock.height}
                      lightSrc={landingScreens.privacyLock.lightSrc}
                      sizes="224px"
                      width={landingScreens.privacyLock.width}
                    />
                  </div>
                </div>
              </div>
            </article>
          </Reveal>
        </div>

        <p className="mt-5 text-center text-xs text-muted-foreground">{workspaceScreenNote}</p>
      </div>
    </section>
  );
}
