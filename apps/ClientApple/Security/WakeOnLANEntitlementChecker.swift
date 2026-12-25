import Foundation
import NetworkAdapters

enum WakeOnLANEntitlementChecker {
    static let multicastEntitlementKey = "com.apple.developer.networking.multicast"
    static let infoPlistConfiguredKey = "VetroMulticastEntitlementConfigured"

    static let appStatus = status()

    static func status(bundle: Bundle = .main) -> WakeOnLANEntitlementStatus {
        let profileData: Data? = if let profileURL = bundle.url(
            forResource: "embedded",
            withExtension: "mobileprovision"
        ) {
            (try? Data(contentsOf: profileURL)) ?? Data()
        } else {
            nil
        }
        return status(
            infoPlistFlag: bundle.object(forInfoDictionaryKey: infoPlistConfiguredKey),
            provisioningProfileData: profileData
        )
    }

    static func status(
        infoPlistFlag: Any?,
        provisioningProfileData: Data?
    ) -> WakeOnLANEntitlementStatus {
        guard parseInfoPlistFlag(infoPlistFlag) else {
            return .missing
        }
        if let provisioningProfileData {
            return parseProvisioningProfileMulticastEntitlement(from: provisioningProfileData) ? .granted : .missing
        }
        return .granted
    }

    static func parseProvisioningProfileMulticastEntitlement(from data: Data) -> Bool {
        let startTag = Data("<plist".utf8)
        let endTag = Data("</plist>".utf8)
        guard let startRange = data.range(of: startTag),
              let endRange = data.range(of: endTag, in: startRange.lowerBound ..< data.endIndex)
        else {
            return false
        }
        let plistData = data[startRange.lowerBound ..< endRange.upperBound]
        guard let plist = try? PropertyListSerialization.propertyList(
                  from: plistData,
                  options: [],
                  format: nil
              ) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let value = entitlements[multicastEntitlementKey] as? NSNumber,
              CFGetTypeID(value) == CFBooleanGetTypeID()
        else {
            return false
        }
        return value.boolValue
    }

    static func parseInfoPlistFlag(_ rawValue: Any?) -> Bool {
        if let number = rawValue as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue
        }
        if let text = rawValue as? String {
            switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "yes", "true", "1":
                return true
            default:
                return false
            }
        }
        return false
    }
}
