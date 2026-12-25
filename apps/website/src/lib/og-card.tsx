import { readFile } from "node:fs/promises";
import { join } from "node:path";

import { ImageResponse } from "next/og";

export const ogSize = { width: 1200, height: 630 };
export const ogContentType = "image/png";

async function assetSource(name: string): Promise<string> {
  const image = await readFile(join(process.cwd(), "assets", name));
  return `data:image/png;base64,${image.toString("base64")}`;
}

export async function openGraphImage(title: string, subtitle: string) {
  const markSrc = await assetSource("vetro-mark.png");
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

export async function openGraphPicture(title: string, subtitle: string) {
  const [markSrc, pictureSrc] = await Promise.all([assetSource("vetro-mark.png"), assetSource("social-card.png")]);

  return new ImageResponse(
    <div style={{ width: "100%", height: "100%", display: "flex", color: "#fafafa" }}>
      {/* eslint-disable-next-line @next/next/no-img-element */}
      <img alt="" height={ogSize.height} src={pictureSrc} style={{ position: "absolute" }} width={ogSize.width} />
      <div
        style={{
          width: 600,
          height: "100%",
          display: "flex",
          flexDirection: "column",
          justifyContent: "space-between",
          padding: "64px 0 64px 72px",
        }}
      >
        <div style={{ display: "flex", alignItems: "center", gap: 18 }}>
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img alt="" height={64} src={markSrc} width={64} />
          <div style={{ display: "flex", fontSize: 22, letterSpacing: 6 }}>VETRO</div>
        </div>
        <div style={{ display: "flex", flexDirection: "column" }}>
          <div style={{ fontSize: 60, lineHeight: 1.08, letterSpacing: -1.5 }}>{title}</div>
          <div style={{ marginTop: 26, fontSize: 27, color: "#c3cbe0" }}>{subtitle}</div>
        </div>
        <div style={{ display: "flex", fontSize: 22, color: "#c3cbe0" }}>vetro.comonad.co.uk</div>
      </div>
    </div>,
    { ...ogSize },
  );
}
