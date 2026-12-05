import Testing
@testable import VetroClient

@MainActor
@Suite("Client Device Model Name")
struct ClientDeviceModelNameTests {
    @Test(
        "The default device name is the marketing model of the hardware, and an unknown model keeps the generic one",
        arguments: [("iPhone18,1", "iPhone 17 Pro"), ("iPhone99,9", "iPhone")]
    )
    func defaultNameIsTheMarketingModel(identifier: String, expected: String) {
        let name = ClientTailnetSettings.deviceModelName(environment: ["SIMULATOR_MODEL_IDENTIFIER": identifier])
        #expect(name == expected)
    }
}
