import XCTest
@testable import AccessibilityPreflightCLI
import AccessibilityPreflightCore
import AccessibilityPreflightReport

final class PreflightWorkflowTests: XCTestCase {
    func testParseArgumentsCapturesReportInput() throws {
        let options = try parseArguments(["report", "--input", "/tmp/report.json"])

        XCTAssertEqual(options.command, .report)
        XCTAssertEqual(options.reportInput, "/tmp/report.json")
    }

    func testParseArgumentsCapturesChecklistPlatform() throws {
        let options = try parseArguments(["checklists", "--platform", "ios"])

        XCTAssertEqual(options.command, .checklists)
        XCTAssertEqual(options.checklistPlatform, "ios")
    }

    func testParseArgumentsRejectsUnsupportedFlag() {
        XCTAssertThrowsError(try parseArguments(["preflight", "--bogus"])) { error in
            XCTAssertEqual(error.localizedDescription, "Unsupported flag --bogus")
        }
    }

    func testScanStaticSourcesSkipsDirectoriesThatEndInSwift() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("Fake.swift", isDirectory: true),
            withIntermediateDirectories: true
        )
        try "import SwiftUI\nText(\"Hello\")\n".write(
            to: root.appendingPathComponent("ContentView.swift"),
            atomically: true,
            encoding: .utf8
        )

        let findings = try scanStaticSources(at: root.path, using: .init())

        XCTAssertEqual(findings.count, 0)
    }

    func testExecuteCLIReportRendersExistingReport() async throws {
        let reportURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("json")
        let report = Report(
            findings: [
                Finding(
                    platform: "ios",
                    surface: "voiceover",
                    severity: .critical,
                    confidence: .proven,
                    title: "Missing label",
                    detail: "Runtime element had empty label",
                    fix: "Set accessibilityLabel",
                    evidence: ["label=''"],
                    file: "WelcomeView.swift",
                    line: 42,
                    verifiedBy: "runtime"
                )
            ],
            assistedChecks: ["Verify VoiceOver order on onboarding screen"]
        )
        try JSONReportWriter.write(report).write(to: reportURL)

        let result = try await executeCLI(arguments: ["report", "--input", reportURL.path])

        XCTAssertTrue(result.output.contains("Accessibility Preflight Report"))
        XCTAssertEqual(result.exitCode, 1)
    }

    func testExecuteCLIChecklistsRendersPlatformChecklist() async throws {
        let result = try await executeCLI(arguments: ["checklists", "--platform", "macos"])

        XCTAssertTrue(result.output.contains("Accessibility Audit Checklist (macOS)"))
        XCTAssertTrue(result.output.contains("Verify keyboard-only reachability"))
        XCTAssertEqual(result.exitCode, 0)
    }

    func testExecuteCLIIosRunCarriesSemanticWarningEvidenceIntoJsonReport() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let projectName = "SemanticFixture.xcodeproj"
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(projectName, isDirectory: true),
            withIntermediateDirectories: true
        )

        let result = try await executeCLI(
            arguments: ["ios-run", "--path", root.path, "--json"],
            dependencies: PreflightDependencies(
                staticScan: { _ in PreflightSliceResult(findings: [], assistedChecks: []) },
                iosRuntime: { _ in
                    PreflightSliceResult(
                        findings: [
                            Finding(
                                platform: "ios",
                                surface: "runtime",
                                severity: .warn,
                                confidence: .assisted,
                                title: "Optional app semantic integration is not installed",
                                detail: "Richer semantic checks are optional and no app code was changed automatically.",
                                fix: "Review the generated artifact and install it only if desired.",
                                evidence: [
                                    "artifact_path=/tmp/.accessibility-preflight/semantic-integration/semanticfixture"
                                ],
                                file: nil,
                                line: nil,
                                verifiedBy: "runtime"
                            )
                        ],
                        assistedChecks: [
                            "Review the generated semantic integration artifact at /tmp/.accessibility-preflight/semantic-integration/semanticfixture"
                        ]
                    )
                },
                macRuntime: { _ in PreflightSliceResult(findings: [], assistedChecks: []) }
            )
        )

        let report = try JSONDecoder().decode(Report.self, from: Data(result.output.utf8))

        XCTAssertEqual(report.findings.first?.title, "Optional app semantic integration is not installed")
        XCTAssertTrue(report.findings.first?.evidence.contains("artifact_path=/tmp/.accessibility-preflight/semantic-integration/semanticfixture") ?? false)
        XCTAssertEqual(
            report.assistedChecks,
            ["Review the generated semantic integration artifact at /tmp/.accessibility-preflight/semantic-integration/semanticfixture"]
        )
        XCTAssertEqual(result.exitCode, 0)
    }
}
