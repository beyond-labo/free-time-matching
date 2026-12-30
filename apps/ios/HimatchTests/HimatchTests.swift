import Foundation
import Testing
@testable import Himatch

@Suite("Himatch app")
@MainActor
struct HimatchTests {
    @Test("表示名はアイマノ")
    func displayName() {
        #expect(HimatchApp.displayName == "アイマノ")
        #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "アイマノ")
    }

    @Test("Bundle IDはcom.beyond-labo.aimano")
    func bundleIdentifier() {
        #expect(Bundle.main.bundleIdentifier == "com.beyond-labo.aimano")
    }

    @Test("Privacy Manifestがアプリに含まれ、UserDefaultsの利用理由を申告する")
    func privacyManifest() throws {
        let url = try #require(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let manifest = try #require(
            PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any]
        )
        let types = try #require(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let userDefaults = types.first {
            $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryUserDefaults"
        }
        #expect(userDefaults?["NSPrivacyAccessedAPITypeReasons"] as? [String] == ["CA92.1"])
        #expect(manifest["NSPrivacyTracking"] as? Bool == false)
    }
}
