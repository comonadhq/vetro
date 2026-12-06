#if DEBUG
    import SwiftUI

    enum ClientScreen: String, CaseIterable, Sendable {
        case workspaceTrackpad = "workspace-trackpad"
        case workspaceKeyboard = "workspace-keyboard"
        case workspaceFunctionKeys = "workspace-function-keys"
        case workspaceTabletop = "workspace-tabletop"
        case surfaceNotice = "surface-notice"
        case pairMac = "pair-mac"
        case pairMacManual = "pair-mac-manual"
        case tailnetSignIn = "tailnet-sign-in"
        case displayFocus = "display-focus"
        case inputCheck = "input-check"
        case deviceGroups = "device-groups"
        case cloudflareAccess = "cloudflare-access"
        case privacyLock = "privacy-lock"
        case failoverBanner = "failover-banner"
    }

    struct ClientGalleryLaunch {
        let screen: ClientScreen
        let colorScheme: ColorScheme
    }

    struct ClientScreenGallery: View {
        let screen: ClientScreen

        @Environment(\.colorScheme) private var colorScheme

        var body: some View {
            fixture
                .overlay(alignment: .topLeading) {
                    Color.clear
                        .frame(width: 1, height: 1)
                        .accessibilityElement()
                        .accessibilityIdentifier("vetro.screen.\(screen.rawValue)")
                        .accessibilityValue(colorScheme == .dark ? "dark" : "light")
                }
        }

        @ViewBuilder private var fixture: some View {
            switch screen {
            case .workspaceTrackpad: WorkspaceFixture.trackpad
            case .workspaceKeyboard: WorkspaceFixture.keyboard
            case .workspaceFunctionKeys: WorkspaceFixture.functionKeys
            case .workspaceTabletop: WorkspaceFixture.tabletop
            case .surfaceNotice: WorkspaceFixture.surfaceNotice
            case .pairMac: SheetFixture.pairMac
            case .pairMacManual: SheetFixture.pairMacManual
            case .tailnetSignIn: SheetFixture.tailnetSignIn
            case .displayFocus: SheetFixture.displayFocus
            case .inputCheck: SheetFixture.inputCheck
            case .deviceGroups: SheetFixture.deviceGroups
            case .cloudflareAccess: SheetFixture.cloudflareAccess
            case .privacyLock: SheetFixture.privacyLock
            case .failoverBanner: SheetFixture.failoverBanner
            }
        }
    }

    struct ScreenPlaceholder: View {
        let title: String
        let fixture: String

        var body: some View {
            VStack(spacing: 8) {
                KitSectionHeader(title: title)
                KitCard {
                    KitValueRow(title: "Fixture", value: fixture)
                }
                KitFooter(text: "This screen has no fixture yet.")
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(KitPalette.standard.canvas.color)
        }
    }
#endif
