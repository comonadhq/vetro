import CoreProtocol
import Foundation
import Testing
@testable import VetroClient

struct VetroClientSmokeTests {
    @Test
    func clientEntitlementMatchesBuildConfiguration() {
        #if VETRO_DISABLE_BILLING
            #expect(ClientRuntimeInfo.entitlementMode == .selfBuilt)
            #expect(ClientRuntimeInfo.statusSummary == "Self-built client ready")
        #else
            #expect(ClientRuntimeInfo.entitlementMode == .storeKitManaged)
            #expect(ClientRuntimeInfo.statusSummary == "Client ready")
        #endif
    }

    @Test
    func clientInfoPlistDeclaresBonjourService() {
        let services = Bundle.main.object(forInfoDictionaryKey: "NSBonjourServices") as? [String]
        #expect(services == ["_vetro._udp"])
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        #expect(version == "0.2.0")
    }

    @Test(
        "VetroClient TestFlight icon, orientations, and compliance [control:client-testflight-metadata]"
    )
    func clientBundleMeetsTestFlightMetadataRequirements() throws {
        let infoURL = try #require(Bundle.main.url(forResource: "Info", withExtension: "plist"))
        let rawData = try Data(contentsOf: infoURL)
        let plist = try #require(
            PropertyListSerialization.propertyList(from: rawData, format: nil) as? [String: Any]
        )

        #expect(plist["CFBundleIdentifier"] as? String == "uk.co.comonad.vetro.client")
        #expect(plist["CFBundleShortVersionString"] as? String == "0.2.0")
        let buildNumber = try #require(plist["CFBundleVersion"] as? String)
        #expect((Int(buildNumber) ?? 0) >= 1)

        let icons = try #require(plist["CFBundleIcons"] as? [String: Any])
        let primaryIcon = try #require(icons["CFBundlePrimaryIcon"] as? [String: Any])
        #expect(primaryIcon["CFBundleIconName"] as? String == "AppIcon")

        let ipadOrientations = try Set(
            #require(plist["UISupportedInterfaceOrientations~ipad"] as? [String])
        )
        #expect(
            ipadOrientations == [
                "UIInterfaceOrientationPortrait",
                "UIInterfaceOrientationPortraitUpsideDown",
                "UIInterfaceOrientationLandscapeLeft",
                "UIInterfaceOrientationLandscapeRight"
            ]
        )
        #expect(plist["ITSAppUsesNonExemptEncryption"] as? Bool == false)
        #expect((plist["NSLocalNetworkUsageDescription"] as? String)?.isEmpty == false)
        #expect((plist["NSCameraUsageDescription"] as? String)?.isEmpty == false)
        #expect((plist["NSFaceIDUsageDescription"] as? String)?.isEmpty == false)
    }

    @Test("VetroClient iOS binaries contain zero VirtualDisplaySPI symbols or class strings [control:vd-ios-zero-spi]")
    func clientBinariesContainZeroVirtualDisplaySPIReferences() throws {
        #expect(NSClassFromString("VTVirtualDisplayHandle") == nil)
        #expect(NSClassFromString("CGVirtualDisplay") == nil)
        #expect(NSClassFromString("CGVirtualDisplayDescriptor") == nil)

        let executableURL = try #require(Bundle.main.executableURL)
        var candidateURLs = [executableURL]
        let debugDylibURL = executableURL.deletingLastPathComponent().appendingPathComponent("VetroClient.debug.dylib")
        if FileManager.default.fileExists(atPath: debugDylibURL.path) {
            candidateURLs.append(debugDylibURL)
        }
        let forbiddenTokens = [
            "CGVirtualDisplay",
            "VTVirtualDisplayHandle",
            "VTCreateVirtualDisplay",
            "VirtualDisplaySPI",
            "VirtualDisplayRuntime"
        ].map { Data($0.utf8) }

        for binaryURL in candidateURLs {
            let bytes = try Data(contentsOf: binaryURL, options: .mappedIfSafe)
            for token in forbiddenTokens {
                #expect(bytes.range(of: token) == nil)
            }
        }
    }
}
