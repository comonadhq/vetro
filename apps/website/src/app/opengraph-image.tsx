import { ogContentType, ogSize, openGraphPicture } from "@/lib/og-card";
import { site } from "@/lib/site";

export const alt = site.title;
export const size = ogSize;
export const contentType = ogContentType;

export default function OpenGraphImage() {
  return openGraphPicture(site.h1, "MIT-licensed. 3 free days with the yearly plan.");
}
