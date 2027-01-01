import { openGraphImage, ogContentType, ogSize } from "@/lib/og-card";
import { support } from "@/lib/support";

export const alt = support.documentTitle;
export const size = ogSize;
export const contentType = ogContentType;

export default function SupportOpenGraphImage() {
  return openGraphImage(support.title, support.description);
}
