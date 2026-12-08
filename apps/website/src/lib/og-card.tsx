import { readFile } from "node:fs/promises";
import { join } from "node:path";

import { ImageResponse } from "next/og";

export const ogSize = { width: 1200, height: 630 };
export const ogContentType = "image/png";

export async function openGraphImage(title: string, subtitle: string) {
  const mark = await readFile(join(process.cwd(), "assets/vetro-mark.png"));
  const markSrc = `data:image/png;base64,${mark.toString("base64")}`;
  const fontSize = title.length > 70 ? 44 : 52;

  return new ImageResponse(
    <div
      style={{
        width: "100%",
        height: "100%",
        display: "flex",
        flexDirection: "column",
        justifyContent: "space-between",
        background: "#000000",
        color: "#fafafa",
        padding: "72px",
      }}
    >
      <div style={{ display: "flex", alignItems: "center", gap: 18 }}>
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img alt="" height={72} src={markSrc} width={72} />
        <div style={{ display: "flex", fontSize: 22, letterSpacing: 6 }}>VETRO</div>
      </div>
      <div style={{ display: "flex", flexDirection: "column", maxWidth: 980 }}>
        <div style={{ fontSize, lineHeight: 1.1, letterSpacing: -1 }}>{title}</div>
        <div style={{ marginTop: 28, fontSize: 28, color: "#c4c4c4" }}>{subtitle}</div>
      </div>
      <div
        style={{
          display: "flex",
          justifyContent: "space-between",
          fontSize: 22,
          color: "#c4c4c4",
        }}
      >
        <div>vetro.comonad.co.uk</div>
        <div>Open source · MIT</div>
      </div>
    </div>,
    { ...ogSize },
  );
}
