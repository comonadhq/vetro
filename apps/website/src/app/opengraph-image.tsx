import { openGraphImage, ogContentType, ogSize } from "@/lib/og-card";
import { site } from "@/lib/site";

export const alt = site.title;
export const size = ogSize;
export const contentType = ogContentType;

export default function OpenGraphImage() {
  return openGraphImage(site.h1, "Free remote control, at home or from anywhere.");
}
