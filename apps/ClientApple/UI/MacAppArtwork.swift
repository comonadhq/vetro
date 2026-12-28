import CoreProtocol
import SwiftUI

struct MacAppArtwork: Sendable {
    let name: String
    let image: CGImage?

    var initials: String {
        let parts = name.split(whereSeparator: \.isWhitespace).prefix(2)
        return String(parts.compactMap(\.first)).uppercased()
    }

    var tint: KitTint {
        let colors: [KitTint] = [.blue, .green, .purple, .orange, .teal, .indigo, .red]
        let index = name.utf8.reduce(0) { ($0 * 31 + Int($1)) % colors.count }
        return colors[index]
    }

    var glyph: KitRowGlyph {
        KitRowGlyph(systemImage: "app", tint: tint, artwork: self)
    }
}

extension WorkspaceStore {
    func macGlyph(for host: PairedHostRecord, tint: KitTint = .blue) -> KitRowGlyph {
        let chosen = chosenIcon(of: host)
        let kind = chosen ?? MacDeviceKind.inferred(from: host.hostName)
        let image = chosen == nil ? firstScreen.macIcons.images[host.publicKeyHex] : nil
        return KitRowGlyph(
            systemImage: kind.systemImage,
            tint: tint,
            artwork: image.map { MacAppArtwork(name: host.hostName, image: $0) }
        )
    }

    var connectedMacGlyph: KitRowGlyph {
        if let key = activeConnectedHostPublicKeyHex {
            if let host = pairedHosts.first(where: { $0.publicKeyHex == key }) {
                return macGlyph(for: host)
            }
            if let image = firstScreen.macIcons.images[key] {
                return KitRowGlyph(
                    systemImage: "display", tint: .blue, artwork: MacAppArtwork(name: macDisplayName, image: image)
                )
            }
        }
        return KitRowGlyph(systemImage: MacDeviceKind.inferred(from: macDisplayName).systemImage, tint: .blue)
    }

    var companionGlyph: KitRowGlyph {
        let app = artwork(name: "ChatGPT", bundle: CompanionCommand.applicationID)
        return app.image == nil ? KitRowGlyph(systemImage: "waveform", tint: .blue) : app.glyph
    }

    func artwork(for window: RecentWindow, on host: PairedHostRecord) -> MacAppArtwork {
        MacAppArtwork(name: window.appName, image: windowIcons.image(window.bundleID, on: host.publicKeyHex))
    }

    func artwork(for window: WindowDescriptor) -> MacAppArtwork {
        artwork(name: window.applicationName, bundle: window.bundleID)
    }

    func artwork(name: String, bundle: String?) -> MacAppArtwork {
        let icon = hidesWindowNames ? nil : windowIcons.image(bundle, on: activeConnectedHostPublicKeyHex)
        return MacAppArtwork(name: name, image: icon)
    }
}

struct MacAppTile: View {
    let artwork: MacAppArtwork
    let size: CGFloat

    var body: some View {
        Group {
            if let image = artwork.image {
                Image(decorative: image, scale: 3)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .scaleEffect(1.14)
            } else if !artwork.initials.isEmpty {
                Text(verbatim: artwork.initials)
                    .font(.system(
                        size: size * (artwork.initials.count == 1 ? 0.57 : 0.45),
                        weight: .bold,
                        design: .rounded
                    ))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                    .padding(.horizontal, size * 0.08)
                    .frame(width: size, height: size)
                    .background(artwork.tint.color.gradient, in: .rect(cornerRadius: size * 0.28, style: .continuous))
            } else {
                KitGlyphTile(systemImage: "app", tint: .gray, size: size)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
