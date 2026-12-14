import { openGraphImage, ogContentType, ogSize } from "@/lib/og-card";
import { privacyPolicy } from "@/lib/privacy-policy";

export const alt = privacyPolicy.documentTitle;
export const size = ogSize;
export const contentType = ogContentType;

export default function PrivacyOpenGraphImage() {
  return openGraphImage(privacyPolicy.title, privacyPolicy.description);
}
