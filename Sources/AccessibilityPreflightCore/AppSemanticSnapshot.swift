import Foundation

public struct AppSemanticSnapshot: Codable, Equatable, Sendable {
    public let appID: String
    public let platform: String
    public let screenID: String
    public let selectedSection: String?
    public let primaryActions: [String]
    public let statusSummaries: [String]
    public let visibleLabels: [String]
    public let interruptionState: String?
    public let buildScheme: String
    public let capturedAt: Date

    public init(
        appID: String,
        platform: String,
        screenID: String,
        selectedSection: String?,
        primaryActions: [String],
        statusSummaries: [String],
        visibleLabels: [String],
        interruptionState: String?,
        buildScheme: String,
        capturedAt: Date
    ) {
        self.appID = appID
        self.platform = platform
        self.screenID = screenID
        self.selectedSection = selectedSection
        self.primaryActions = primaryActions
        self.statusSummaries = statusSummaries
        self.visibleLabels = visibleLabels
        self.interruptionState = interruptionState
        self.buildScheme = buildScheme
        self.capturedAt = capturedAt
    }

    private enum CodingKeys: String, CodingKey {
        case appID = "app_id"
        case platform
        case screenID = "screen_id"
        case selectedSection = "selected_section"
        case primaryActions = "primary_actions"
        case statusSummaries = "status_summaries"
        case visibleLabels = "visible_labels"
        case interruptionState = "interruption_state"
        case buildScheme = "build_scheme"
        case capturedAt = "captured_at"
    }
}
