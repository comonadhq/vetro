"use client";

import {
  Accordion as UiAccordion,
  AccordionHeader as UiAccordionHeader,
  AccordionItem as UiAccordionItem,
  AccordionPanel as UiAccordionPanel,
  AccordionTrigger as UiAccordionTrigger,
} from "@ui-sdk/react/accordion";
import { ChevronDown } from "lucide-react";
import type { ComponentProps, ReactNode } from "react";

import { cn } from "@/lib/utils";

function Accordion(props: ComponentProps<typeof UiAccordion>) {
  return <UiAccordion hiddenUntilFound {...props} />;
}

function AccordionItem({
  className,
  ...props
}: Omit<ComponentProps<typeof UiAccordionItem>, "className"> & { className?: string }) {
  return <UiAccordionItem className={cn("border-b border-border", className)} {...props} />;
}

function AccordionTrigger({
  className,
  children,
  ...props
}: Omit<ComponentProps<typeof UiAccordionTrigger>, "children" | "className"> & {
  className?: string;
  children?: ReactNode;
}) {
  return (
    <UiAccordionHeader className="flex">
      <UiAccordionTrigger
        className={cn(
          "flex flex-1 cursor-pointer items-center justify-between gap-4 py-5 text-left text-base font-medium transition-colors hover:text-foreground/75 data-open:[&>svg]:rotate-180",
          className,
        )}
        {...props}
      >
        {children}
        <ChevronDown aria-hidden className="size-4 shrink-0 text-muted-foreground transition-transform duration-200" />
      </UiAccordionTrigger>
    </UiAccordionHeader>
  );
}

function AccordionContent({
  className,
  children,
  ...props
}: Omit<ComponentProps<typeof UiAccordionPanel>, "children" | "className"> & {
  className?: string;
  children?: ReactNode;
}) {
  return (
    <UiAccordionPanel {...props}>
      <div className={cn("pb-5 text-sm leading-6 text-muted-foreground", className)}>{children}</div>
    </UiAccordionPanel>
  );
}

export { Accordion, AccordionContent, AccordionItem, AccordionTrigger };
