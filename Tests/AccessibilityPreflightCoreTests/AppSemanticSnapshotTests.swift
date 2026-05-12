import XCTest
@testable import AccessibilityPreflightCore

final class AppSemanticSnapshotTests: XCTestCase {
    func testSnapshotDecodesCanonicalPayload() throws {
        let json = """
        {
          "app_id": "com.modus.homefront",
          "platform": "ios",
          "screen_id": "dashboard",
          "selected_section": "Dashboard",
          "primary_actions": ["Dashboard", "Protection"],
          "status_summaries": ["Score 92", "DNS Protection On"],
          "visible_labels": ["HomeFront", "Security score"],
          "interruption_state": "none",
          "build_scheme": "HomeFrontMobile",
          "captured_at": "2026-04-20T12:00:00Z"
        }
        """

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let snapshot = try decoder.decode(AppSemanticSnapshot.self, from: Data(json.utf8))

        XCTAssertEqual(snapshot.appID, "com.modus.homefront")
        XCTAssertEqual(snapshot.platform, "ios")
        XCTAssertEqual(snapshot.screenID, "dashboard")
        XCTAssertEqual(snapshot.selectedSection, "Dashboard")
        XCTAssertEqual(snapshot.primaryActions, ["Dashboard", "Protection"])
        XCTAssertEqual(snapshot.statusSummaries, ["Score 92", "DNS Protection On"])
        XCTAssertEqual(snapshot.visibleLabels, ["HomeFront", "Security score"])
        XCTAssertEqual(snapshot.interruptionState, "none")
        XCTAssertEqual(snapshot.buildScheme, "HomeFrontMobile")
        XCTAssertEqual(snapshot.capturedAt, ISO8601DateFormatter().date(from: "2026-04-20T12:00:00Z"))
    }

    func testSnapshotEncodesCanonicalKeysWithIso8601Date() throws {
        let snapshot = AppSemanticSnapshot(
            appID: "com.modus.enclave",
            platform: "ios",
            screenID: "onboarding",
            selectedSection: nil,
            primaryActions: ["Continue", "Learn more"],
            statusSummaries: ["Connected"],
            visibleLabels: ["Enclave"],
            interruptionState: "modal",
            buildScheme: "Enclave",
            capturedAt: ISO8601DateFormatter().date(from: "2026-04-20T18:30:00Z")!
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]

        let data = try encoder.encode(snapshot)
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))

        XCTAssertTrue(json.contains("\"app_id\":\"com.modus.enclave\""))
        XCTAssertTrue(json.contains("\"build_scheme\":\"Enclave\""))
        XCTAssertTrue(json.contains("\"captured_at\":\"2026-04-20T18:30:00Z\""))
        XCTAssertTrue(json.contains("\"primary_actions\":[\"Continue\",\"Learn more\"]"))
    }
}
