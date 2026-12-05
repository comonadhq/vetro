import { ImageResponse } from "next/og";

export const alt = "Vetro — end-to-end encrypted remote control for your Mac";
export const size = { width: 1200, height: 630 };
export const contentType = "image/png";

export default function OpenGraphImage() {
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
      <div style={{ display: "flex", fontSize: 22, letterSpacing: 6 }}>VETRO</div>
      <div style={{ display: "flex", flexDirection: "column", maxWidth: 920 }}>
        <div style={{ fontSize: 64, lineHeight: 1.05, letterSpacing: -2 }}>
          End-to-end encrypted remote control for your Mac.
        </div>
        <div style={{ marginTop: 28, fontSize: 28, color: "#c4c4c4" }}>
          iPhone and iPad. LAN, Tailscale, Cloudflare Tunnel.
        </div>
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
    { ...size },
  );
}
