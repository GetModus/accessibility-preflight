import Foundation
import AccessibilityPreflightBuild
import AccessibilityPreflightReport
import AccessibilityPreflightCore

public enum IOSRuntimeVerifierError: LocalizedError {
    case missingBundleIdentifier(String)

    public var errorDescription: String? {
        switch self {
        case .missingBundleIdentifier(let scheme):
            return "Built iOS app for scheme \(scheme) did not expose a bundle identifier."
        }
    }
}

public struct IOSRuntimeVerifier {
    private let targetResolver: (String) throws -> ResolvedBuildTarget
    private let builder: (ResolvedBuildTarget, String) throws -> BuildResult
    private let simulatorBootstrap: SimulatorBootstrap
    private let dynamicTypePass: DynamicTypePass
    private let screenInspector: SimulatorScreenInspector
    private let semanticIntegrationAdvisor: (String, String, String) throws -> SemanticIntegrationAdvice
    private let semanticSnapshotReader: SemanticSnapshotReader

    public init(
        targetResolver: @escaping (String) throws -> ResolvedBuildTarget = XcodeProjectLocator.resolveBuildTarget,
        builder: @escaping (ResolvedBuildTarget, String) throws -> BuildResult = XcodeBuilder.defaultBuild,
        simulatorBootstrap: SimulatorBootstrap = .init(),
        dynamicTypePass: DynamicTypePass = .init(),
        screenInspector: SimulatorScreenInspector = .init(),
        semanticIntegrationAdvisor: @escaping (String, String, String) throws -> SemanticIntegrationAdvice = { projectRoot, appRoot, appSlug in
            try SemanticIntegrationAdvisor().advise(projectRoot: projectRoot, appRoot: appRoot, appSlug: appSlug)
        },
        semanticSnapshotReader: SemanticSnapshotReader = .init()
    ) {
        self.targetResolver = targetResolver
        self.builder = builder
        self.simulatorBootstrap = simulatorBootstrap
        self.dynamicTypePass = dynamicTypePass
        self.screenInspector = screenInspector
        self.semanticIntegrationAdvisor = semanticIntegrationAdvisor
        self.semanticSnapshotReader = semanticSnapshotReader
    }

    public func verify(
        projectRoot: String,
        simulatorID: String,
        semanticSnapshotOverridePath: String? = nil
    ) async throws -> RuntimeVerificationResult {
        let target = try targetResolver(projectRoot)
        let device = try simulatorBootstrap.resolveDevice(simulatorID: simulatorID)
        let build = try builder(target, "platform=iOS Simulator,id=\(device.identifier)")
        guard let bundleIdentifier = build.bundleIdentifier else {
            throw IOSRuntimeVerifierError.missingBundleIdentifier(build.scheme)
        }
        let appSlug = Self.semanticAppSlug(for: target, build: build)
        let semanticAdvice = try? semanticIntegrationAdvisor(projectRoot, projectRoot, appSlug)
        let semanticSnapshotPath = semanticSnapshotOverridePath ?? Self.semanticSnapshotPath()
        let semanticLaunchRequest = Self.semanticLaunchRequest(
            bundleIdentifier: bundleIdentifier,
            outputPath: semanticSnapshotPath
        )

        try? simulatorBootstrap.terminateApp(bundleIdentifier: bundleIdentifier, on: device)
        try? simulatorBootstrap.uninstallApp(bundleIdentifier: bundleIdentifier, on: device)
        try simulatorBootstrap.installApp(at: build.buildPath, on: device)
        let firstLaunch = try simulatorBootstrap.launchApp(
            request: semanticLaunchRequest,
            on: device
        )
        try? simulatorBootstrap.terminateApp(bundleIdentifier: bundleIdentifier, on: device)
        let relaunch = try simulatorBootstrap.launchApp(
            request: semanticLaunchRequest,
            on: device
        )
        let defaultInspection = try? screenInspector.inspect(on: device, label: "default")

        var findings = [
            Finding(
                platform: "ios",
                surface: "runtime",
                severity: .info,
                confidence: .proven,
                title: "iOS clean-install launch sequence succeeded",
                detail: "Built \(build.scheme) for iOS Simulator, launched it from a clean install, then relaunched the same build.",
                fix: "Continue with VoiceOver, Voice Control, and Dynamic Type checks against the verified simulator build.",
                evidence: [
                    "device=\(device.name) (\(device.identifier))",
                    "bundle_id=\(bundleIdentifier)",
                    "app_path=\(build.buildPath)",
                    "scheme=\(build.scheme)",
                    "first_launch_output=\(firstLaunch.launchOutput)",
                    "relaunch_output=\(relaunch.launchOutput)"
                ] + (firstLaunch.processIdentifier.map { ["first_launch_pid=\($0)"] } ?? []) +
                    (relaunch.processIdentifier.map { ["relaunch_pid=\($0)"] } ?? []),
                file: nil,
                line: nil,
                verifiedBy: "runtime"
            )
        ]

        var dynamicTypeInspection: SimulatorScreenInspectionResult?
        let dynamicTypeAudit = dynamicTypePass.run(
            bundleIdentifier: bundleIdentifier,
            on: device,
            using: simulatorBootstrap
        ) {
            dynamicTypeInspection = try? screenInspector.inspect(on: device, label: "dynamic-type")
        }

        switch dynamicTypeAudit {
        case .completed(let sweep):
            findings.append(
                Finding(
                    platform: "ios",
                    surface: "dynamic_type",
                    severity: .info,
                    confidence: .proven,
                    title: "Dynamic Type accessibility launch succeeded",
                    detail: "The simulator launched \(build.scheme) at \(sweep.auditedContentSizeCategory) after verifying the clean-install sequence.",
                    fix: "Review the launched screens for clipping, truncation, overlap, and broken hierarchy at the exercised accessibility size.",
                    evidence: [
                        "device=\(sweep.launch.device.name) (\(sweep.launch.device.identifier))",
                        "bundle_id=\(bundleIdentifier)",
                        "scheme=\(build.scheme)",
                        "original_content_size=\(sweep.originalContentSizeCategory)",
                        "audited_content_size=\(sweep.auditedContentSizeCategory)",
                        "dynamic_type_launch_output=\(sweep.launch.launchOutput)"
                    ] +
                        (dynamicTypeInspection.map { ["screenshot=\($0.screenshotPath)"] } ?? []) +
                        (sweep.launch.processIdentifier.map { ["dynamic_type_launch_pid=\($0)"] } ?? []),
                    file: nil,
                    line: nil,
                    verifiedBy: "runtime"
                )
            )
            findings.append(contentsOf: makeDynamicTypeInspectionFindings(from: dynamicTypeInspection))
        case .skipped(let reason):
            findings.append(
                Finding(
                    platform: "ios",
                    surface: "dynamic_type",
                    severity: .warn,
                    confidence: .assisted,
                    title: "Dynamic Type sweep requires manual follow-up",
                    detail: "The simulator build was verified, but the automated Dynamic Type sweep could not complete.",
                    fix: "Run a manual review at accessibility-extra-extra-extra-large and confirm clipping, truncation, and overlap behavior.",
                    evidence: [
                        "device=\(device.name) (\(device.identifier))",
                        "bundle_id=\(bundleIdentifier)",
                        "scheme=\(build.scheme)",
                        "reason=\(reason)"
                    ],
                    file: nil,
                    line: nil,
                    verifiedBy: "runtime"
                )
            )
        }

        findings.append(contentsOf: makeVoiceControlFindings(from: defaultInspection))

        var assistedChecks = [
            "Review Voice Control targeting for primary actions after the clean-install and relaunch sequence.",
            "Review VoiceOver focus order in the launched simulator build.",
            "Review onboarding, permission, and empty-state flows reached during the clean-install sequence."
        ]
        if let defaultInspection, hasUsefulReadingOrder(defaultInspection.readingOrder) {
            assistedChecks.append(
                "Compare VoiceOver focus order against this on-screen reading order: \(defaultInspection.readingOrder.joined(separator: " -> "))"
            )
        }
        assistedChecks.append(contentsOf: dynamicTypePass.assistedChecks(for: dynamicTypeAudit))

        var artifacts: [String] = []
        mergeSemanticEvidence(
            into: &findings,
            assistedChecks: &assistedChecks,
            artifacts: &artifacts,
            advice: semanticAdvice,
            snapshotPath: semanticSnapshotPath,
            build: build,
            bundleIdentifier: bundleIdentifier
        )

        return RuntimeVerificationResult(
            findings: findings,
            assistedChecks: assistedChecks,
            artifacts: artifacts
        )
    }
}

private extension IOSRuntimeVerifier {
    func mergeSemanticEvidence(
        into findings: inout [Finding],
        assistedChecks: inout [String],
        artifacts: inout [String],
        advice: SemanticIntegrationAdvice?,
        snapshotPath: String,
        build: BuildResult,
        bundleIdentifier: String
    ) {
        guard let advice else {
            return
        }

        switch advice.status {
        case .installed:
            guard let snapshot = try? semanticSnapshotReader.read(from: snapshotPath) else {
                return
            }

            findings.append(
                Finding(
                    platform: "ios",
                    surface: "runtime",
                    severity: .info,
                    confidence: .proven,
                    title: "App semantic snapshot enriched runtime verification",
                    detail: "The app exported semantic screen context during the simulator run, which supplements OCR-based runtime checks.",
                    fix: "Use the exported semantic context to focus VoiceOver, Voice Control, and state-verification follow-up on the declared actions and summaries.",
                    evidence: semanticEvidence(from: snapshot, snapshotPath: snapshotPath),
                    file: nil,
                    line: nil,
                    verifiedBy: "app_semantic"
                )
            )
            assistedChecks.append(contentsOf: semanticAssistedChecks(from: snapshot))
            artifacts.append(snapshotPath)
        case .missing:
            let artifactPath = advice.artifactPath ?? "unavailable"
            findings.append(
                Finding(
                    platform: "ios",
                    surface: "runtime",
                    severity: .warn,
                    confidence: .assisted,
                    title: "Optional app semantic integration is not installed",
                    detail: "Richer semantic checks are optional and no app code was changed automatically.",
                    fix: "Review the generated artifact and install it manually if you want app-declared semantic evidence in future runtime audits.",
                    evidence: [
                        "artifact_path=\(artifactPath)",
                        "bundle_id=\(bundleIdentifier)",
                        "scheme=\(build.scheme)",
                        "warning=\(advice.warningText)"
                    ],
                    file: nil,
                    line: nil,
                    verifiedBy: "runtime"
                )
            )
            if let artifactPath = advice.artifactPath {
                assistedChecks.append("Review the generated semantic integration artifact at \(artifactPath)")
                artifacts.append(artifactPath)
            }
        }
    }

    func makeVoiceControlFindings(from inspection: SimulatorScreenInspectionResult?) -> [Finding] {
        guard let inspection, !inspection.duplicateCommandNames.isEmpty else {
            return []
        }

        return [
            Finding(
                platform: "ios",
                surface: "voice_control",
                severity: .warn,
                confidence: .heuristic,
                title: "Visible command names may be ambiguous for Voice Control",
                detail: "The simulator screenshot contains repeated visible labels that may map to ambiguous Voice Control phrases.",
                fix: "Rename repeated visible actions or add clearer accessible labels so spoken commands map uniquely.",
                evidence: [
                    "duplicates=\(inspection.duplicateCommandNames.joined(separator: ", "))",
                    "screenshot=\(inspection.screenshotPath)"
                ],
                file: nil,
                line: nil,
                verifiedBy: "runtime"
            )
        ]
    }

    func makeDynamicTypeInspectionFindings(from inspection: SimulatorScreenInspectionResult?) -> [Finding] {
        guard let inspection else {
            return []
        }

        var findings: [Finding] = []

        if !inspection.truncationCandidates.isEmpty {
            findings.append(
                Finding(
                    platform: "ios",
                    surface: "dynamic_type",
                    severity: .warn,
                    confidence: .heuristic,
                    title: "Text may be truncated at accessibility Dynamic Type size",
                    detail: "OCR on the accessibility-size simulator screenshot found visible text that appears ellipsized or cut off.",
                    fix: "Review the affected screen at accessibility-extra-extra-extra-large and remove clipping or truncation in critical copy.",
                    evidence: [
                        "candidates=\(inspection.truncationCandidates.joined(separator: " | "))",
                        "screenshot=\(inspection.screenshotPath)"
                    ],
                    file: nil,
                    line: nil,
                    verifiedBy: "runtime"
                )
            )
        }

        if !inspection.crowdedTextPairs.isEmpty {
            findings.append(
                Finding(
                    platform: "ios",
                    surface: "dynamic_type",
                    severity: .warn,
                    confidence: .heuristic,
                    title: "Text regions appear crowded at accessibility Dynamic Type size",
                    detail: "OCR bounding boxes on the accessibility-size simulator screenshot overlap enough to suggest crowded or colliding content.",
                    fix: "Review the affected screen at accessibility-extra-extra-extra-large and increase layout flexibility, spacing, or wrapping behavior.",
                    evidence: [
                        "pairs=\(inspection.crowdedTextPairs.joined(separator: " | "))",
                        "screenshot=\(inspection.screenshotPath)"
                    ],
                    file: nil,
                    line: nil,
                    verifiedBy: "runtime"
                )
            )
        }

        return findings
    }

    func hasUsefulReadingOrder(_ readingOrder: [String]) -> Bool {
        readingOrder.count >= 2
    }

    func semanticEvidence(from snapshot: AppSemanticSnapshot, snapshotPath: String) -> [String] {
        var evidence = [
            "app_id=\(snapshot.appID)",
            "screen_id=\(snapshot.screenID)",
            "build_scheme=\(snapshot.buildScheme)",
            "captured_at=\(ISO8601DateFormatter().string(from: snapshot.capturedAt))",
            "snapshot_path=\(snapshotPath)"
        ]
        if let selectedSection = snapshot.selectedSection, !selectedSection.isEmpty {
            evidence.append("selected_section=\(selectedSection)")
        }
        if !snapshot.primaryActions.isEmpty {
            evidence.append("primary_actions=\(snapshot.primaryActions.joined(separator: ", "))")
        }
        if !snapshot.statusSummaries.isEmpty {
            evidence.append("status_summaries=\(snapshot.statusSummaries.joined(separator: " | "))")
        }
        if !snapshot.visibleLabels.isEmpty {
            evidence.append("visible_labels=\(snapshot.visibleLabels.joined(separator: " | "))")
        }
        if let interruptionState = snapshot.interruptionState, !interruptionState.isEmpty {
            evidence.append("interruption_state=\(interruptionState)")
        }
        return evidence
    }

    func semanticAssistedChecks(from snapshot: AppSemanticSnapshot) -> [String] {
        var checks: [String] = []
        if !snapshot.primaryActions.isEmpty {
            checks.append(
                "Review app-declared primary actions during VoiceOver and Voice Control checks: \(snapshot.primaryActions.joined(separator: ", "))"
            )
        }
        if !snapshot.statusSummaries.isEmpty {
            checks.append(
                "Confirm the announced status matches the app semantic summaries: \(snapshot.statusSummaries.joined(separator: " | "))"
            )
        }
        return checks
    }

    static func semanticLaunchRequest(bundleIdentifier: String, outputPath: String? = nil) -> SimulatorLaunchRequest {
        SimulatorLaunchRequest(
            bundleIdentifier: bundleIdentifier,
            environment: semanticLaunchEnvironment(outputPath: outputPath)
        )
    }

    static func semanticLaunchEnvironment(outputPath: String? = nil) -> [String: String] {
        [
            "ACCESSIBILITY_PREFLIGHT_OUTPUT_PATH": outputPath ?? semanticSnapshotPath(),
            "ACCESSIBILITY_PREFLIGHT_SEMANTICS": "1"
        ]
    }

    static func semanticSnapshotPath() -> String {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("accessibility-preflight-\(UUID().uuidString)")
            .appendingPathExtension("json")
            .path
    }

    static func semanticAppSlug(for target: ResolvedBuildTarget, build: BuildResult) -> String {
        let preferredName = [build.scheme, target.schemeName, XcodeProjectLocator.defaultSchemeName(for: target.projectName)]
            .first(where: { !$0.isEmpty }) ?? "ios-app"
        let lowercase = preferredName.lowercased()
        return lowercase
            .replacingOccurrences(of: ".xcodeproj", with: "")
            .replacingOccurrences(of: " ", with: "-")
    }
}
