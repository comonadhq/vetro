import { openGraphImage, ogContentType, ogSize } from "@/lib/og-card";
import { termsOfUse } from "@/lib/terms-of-use";

export const alt = termsOfUse.documentTitle;
export const size = ogSize;
export const contentType = ogContentType;

export default function TermsOpenGraphImage() {
  return openGraphImage(termsOfUse.title, termsOfUse.description);
}
