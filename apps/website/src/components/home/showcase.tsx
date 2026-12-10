"use client";

import {
  Carousel,
  CarouselContent,
  CarouselIndicator,
  CarouselIndicatorGroup,
  CarouselItem,
  CarouselNext,
  CarouselPrevious,
  CarouselViewport,
  createCarouselController,
} from "@ui-sdk/react/carousel";
import { ChevronLeft, ChevronRight } from "lucide-react";
import { useState } from "react";

import { RichText } from "@/components/rich-text";
import { PhoneFrame, ThemeScreen } from "@/components/theme-screen";
import {
  abilitiesHeading,
  abilityBlocks,
  showcaseSlides,
  workspaceScreenNote,
} from "@/lib/page-copy";

export function Showcase() {
  const [carousel] = useState(createCarouselController);

  return (
    <section className="overflow-x-clip border-b border-border py-16 md:py-24" id="screens">
      <div className="mx-auto flex max-w-6xl flex-wrap items-end justify-between gap-6 px-4 md:px-6">
        <div className="max-w-3xl">
          <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">On your phone</p>
          <h2 className="mt-3 text-3xl leading-[1.08] font-semibold tracking-tight text-balance sm:text-5xl">
            {abilitiesHeading}
          </h2>
        </div>
        <div className="flex items-center gap-2">
          <CarouselPrevious
            aria-label="Previous screen"
            className="inline-flex size-11 cursor-pointer items-center justify-center rounded-full border border-border bg-surface text-foreground transition-colors hover:bg-foreground hover:text-background data-disabled:cursor-default data-disabled:opacity-35 data-disabled:hover:bg-surface data-disabled:hover:text-foreground"
            controller={carousel}
          >
            <ChevronLeft aria-hidden className="size-5" />
          </CarouselPrevious>
          <CarouselNext
            aria-label="Next screen"
            className="inline-flex size-11 cursor-pointer items-center justify-center rounded-full border border-border bg-surface text-foreground transition-colors hover:bg-foreground hover:text-background data-disabled:cursor-default data-disabled:opacity-35 data-disabled:hover:bg-surface data-disabled:hover:text-foreground"
            controller={carousel}
          >
            <ChevronRight aria-hidden className="size-5" />
          </CarouselNext>
        </div>
      </div>

      <ul className="mx-auto mt-10 grid max-w-6xl gap-4 px-4 md:px-6 lg:grid-cols-2">
        {abilityBlocks.map((block) => (
          <li className="rounded-3xl border border-border bg-surface p-6 sm:p-8" key={block.title}>
            <h3 className="text-xl leading-snug font-semibold tracking-tight text-balance">{block.title}</h3>
            <p className="mt-3 text-sm leading-6 text-muted-foreground sm:text-base sm:leading-7">
              <RichText runs={block.body} />
            </p>
          </li>
        ))}
      </ul>

      <Carousel align="start" aria-label="Vetro iPhone screens" className="mt-10" controller={carousel}>
        <CarouselViewport className="no-scrollbar px-4 pb-2 sm:px-6 lg:px-[max(1.5rem,calc((100vw-72rem)/2+1.5rem))]">
          <CarouselContent className="gap-5">
            {showcaseSlides.map((slide) => (
              <CarouselItem
                className="w-[min(86vw,25rem)] shrink-0 sm:w-[min(82vw,42rem)]"
                key={slide.id}
              >
                <div className="grid h-full grid-rows-[auto_1fr] overflow-hidden rounded-3xl border border-border bg-surface sm:grid-cols-[1.05fr_0.95fr] sm:grid-rows-1">
                  <div className="flex flex-col justify-center p-7 sm:p-10">
                    <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">{slide.eyebrow}</p>
                    <h3 className="mt-2.5 text-2xl leading-tight font-semibold tracking-tight text-balance sm:text-3xl">
                      {slide.title}
                    </h3>
                    <p className="mt-3 text-sm leading-6 text-muted-foreground sm:text-base sm:leading-7">
                      {slide.body}
                    </p>
                  </div>
                  <div className="flex items-end justify-center px-6 pt-2 sm:px-8 sm:pt-8">
                    <PhoneFrame className="w-[14.5rem] translate-y-4 rounded-b-none border-b-0 pb-0 sm:w-[16rem]">
                      <ThemeScreen
                        alt={slide.alt}
                        darkSrc={slide.darkSrc}
                        height={slide.height}
                        lightSrc={slide.lightSrc}
                        sizes="(min-width: 640px) 256px, 232px"
                        width={slide.width}
                      />
                    </PhoneFrame>
                  </div>
                </div>
              </CarouselItem>
            ))}
          </CarouselContent>
        </CarouselViewport>

        <CarouselIndicatorGroup
          aria-label="Choose a screen"
          className="mt-6 flex items-center justify-center gap-2 px-4"
        >
          {showcaseSlides.map((slide, index) => (
            <CarouselIndicator
              aria-label={slide.eyebrow}
              className="h-2 w-2 cursor-pointer rounded-full bg-foreground/25 transition-all hover:bg-foreground/50 data-selected:w-6 data-selected:bg-foreground"
              key={slide.id}
              page={index + 1}
            />
          ))}
        </CarouselIndicatorGroup>
        <p className="mt-4 px-4 text-center text-xs text-muted-foreground">{workspaceScreenNote}</p>
      </Carousel>
    </section>
  );
}
