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
  const fontSize = title.length > 70 ? 44 : 54;

  return new ImageResponse(
    <div
      style={{
        width: "100%",
        height: "100%",
        display: "flex",
        flexDirection: "column",
        justifyContent: "space-between",
        background: "#08090b",
        color: "#f5f4f1",
        position: "relative",
      }}
    >
      <div
        style={{
          width: "100%",
          height: 4,
          background: "linear-gradient(64deg, #2f6fe4 0%, #bfe4ff 52%, #ffa95e 100%)",
          display: "flex",
        }}
      />
      <div
        style={{
          flex: 1,
          display: "flex",
          flexDirection: "column",
          justifyContent: "space-between",
          padding: "64px 72px 68px 72px",
        }}
      >
        <div style={{ display: "flex", alignItems: "center", gap: 18 }}>
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img alt="" height={72} src={markSrc} width={72} />
          <div style={{ display: "flex", fontSize: 22, letterSpacing: 6, color: "#f5f4f1" }}>VETRO</div>
        </div>
        <div style={{ display: "flex", flexDirection: "column", maxWidth: 980 }}>
          <div style={{ fontSize, lineHeight: 1.04, letterSpacing: -1.8, fontWeight: 700 }}>{title}</div>
          <div style={{ marginTop: 24, fontSize: 28, color: "#a3a7b0" }}>{subtitle}</div>
        </div>
        <div
          style={{
            display: "flex",
            justifyContent: "space-between",
            fontSize: 20,
            color: "#8aaeff",
          }}
        >
          <div>vetro.comonad.co.uk</div>
          <div style={{ color: "#ffa95e" }}>Open source · MIT · Noise_IK</div>
        </div>
      </div>
    </div>,
    { ...ogSize },
  );
}

export async function openGraphPicture(title: string, subtitle: string) {
  const [markSrc, pictureSrc] = await Promise.all([assetSource("vetro-mark.png"), assetSource("social-card.png")]);

  return new ImageResponse(
    <div style={{ width: "100%", height: "100%", display: "flex", flexDirection: "column", color: "#f5f4f1", background: "#08090b" }}>
      <div
        style={{
          width: "100%",
          height: 4,
          background: "linear-gradient(64deg, #2f6fe4 0%, #bfe4ff 52%, #ffa95e 100%)",
          display: "flex",
        }}
      />
      <div style={{ position: "relative", flex: 1, display: "flex" }}>
        {/* eslint-disable-next-line @next/next/no-img-element */}
        <img alt="" height={ogSize.height} src={pictureSrc} style={{ position: "absolute", inset: 0 }} width={ogSize.width} />
        <div
          style={{
            width: 610,
            height: "100%",
            display: "flex",
            flexDirection: "column",
            justifyContent: "space-between",
            padding: "56px 0 60px 72px",
            position: "relative",
          }}
        >
          <div style={{ display: "flex", alignItems: "center", gap: 18 }}>
            {/* eslint-disable-next-line @next/next/no-img-element */}
            <img alt="" height={64} src={markSrc} width={64} />
            <div style={{ display: "flex", fontSize: 22, letterSpacing: 6 }}>VETRO</div>
          </div>
          <div style={{ display: "flex", flexDirection: "column" }}>
            <div style={{ fontSize: 58, lineHeight: 1.04, letterSpacing: -1.8, fontWeight: 700 }}>{title}</div>
            <div style={{ marginTop: 24, fontSize: 26, color: "#a3a7b0" }}>{subtitle}</div>
          </div>
          <div style={{ display: "flex", fontSize: 20, color: "#8aaeff" }}>vetro.comonad.co.uk</div>
        </div>
      </div>
    </div>,
    { ...ogSize },
  );
}
