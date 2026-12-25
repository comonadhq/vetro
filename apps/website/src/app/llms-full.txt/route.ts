import { llmsFullTxt } from "@/lib/llms";
import { loadNewestMacRelease } from "@/lib/mac-release";

export const dynamic = "force-static";
export const revalidate = 300;

export async function GET() {
  return new Response(llmsFullTxt(await loadNewestMacRelease()), {
    headers: {
      "Content-Type": "text/plain; charset=utf-8",
    },
  });
}
