import Foundation
import AccessibilityPreflightCore
import AccessibilityPreflightReport
import AccessibilityPreflightStatic
import AccessibilityPreflightBuild
import AccessibilityPreflightIOSRuntime
import AccessibilityPreflightMacRuntime

struct CLIOptions {
    var command: CLICommand = .preflight
    var path: String = "."
    var json = false
    var reportInput: String?
    var checklistPlatform: String?
}

struct CLIExecutionResult {
    let output: String
    let exitCode: Int
}

func parseArguments(_ arguments: [String]) throws -> CLIOptions {
    var options = CLIOptions()
    var positionals: [String] = []
    var iterator = arguments.makeIterator()

    while let argument = iterator.next() {
        switch argument {
        case "--json":
            options.json = true
        case "--path", "-p":
            guard let value = iterator.next() else {
                throw CLIError.missingValue(flag: argument)
            }
            options.path = value
        case "--input":
            guard let value = iterator.next() else {
                throw CLIError.missingValue(flag: argument)
            }
            options.reportInput = value
        case "--platform":
            guard let value = iterator.next() else {
                throw CLIError.missingValue(flag: argument)
            }
            options.checklistPlatform = value
        case let value where value.hasPrefix("-"):
            throw CLIError.unsupportedFlag(value)
        default:
            positionals.append(argument)
        }
    }

    if let first = positionals.first {
        if let command = CLICommand(argument: first) {
            options.command = command
            if positionals.count > 1 {
                switch command {
                case .report:
                    options.reportInput = positionals[1]
                case .checklists:
                    options.checklistPlatform = positionals[1]
                default:
                    options.path = positionals[1]
                }
            }
        } else {
            options.path = first
        }
    }

    return options
}

func executeCLI(arguments: [String], dependencies: PreflightDependencies = makeLiveDependencies()) async throws -> CLIExecutionResult {
    let options = try parseArguments(arguments)

    switch options.command {
    case .preflight, .static, .iosRun, .macosRun:
        let runner = PreflightRunner(dependencies: dependencies)
        let result = try await runner.run(path: options.path, command: options.command)
        let report = makeReport(from: result)
        return CLIExecutionResult(
            output: try TerminalRenderer.render(report, format: options.json ? .json : .terminal),
            exitCode: report.findings.contains(where: { $0.severity == .critical }) ? 1 : 0
        )
    case .report:
        let report = try loadReport(from: options)
        return CLIExecutionResult(
            output: try TerminalRenderer.render(report, format: options.json ? .json : .terminal),
            exitCode: report.findings.contains(where: { $0.severity == .critical }) ? 1 : 0
        )
    case .checklists:
        let platform = try checklistPlatform(from: options)
        return CLIExecutionResult(
            output: options.json ? try renderChecklistJSON(for: platform) : renderChecklist(for: platform),
            exitCode: 0
        )
    }
}

func makeLiveDependencies() -> PreflightDependencies {
    let staticScanner = StaticScanner()
    let iosVerifier = IOSRuntimeVerifier()
    let macVerifier = MacRuntimeVerifier()

    return PreflightDependencies(
        staticScan: { project in
            let findings = try scanStaticSources(at: project.rootPath, using: staticScanner)
            return PreflightSliceResult(
                findings: findings,
                assistedChecks: [
                    "Scanned \(findings.count) static accessibility finding(s) across Swift sources."
                ]
            )
        },
        iosRuntime: { project in
            let runtimeResult = try await iosVerifier.verify(projectRoot: project.rootPath, simulatorID: "booted")
            return PreflightSliceResult(
                findings: runtimeResult.findings,
                assistedChecks: runtimeResult.assistedChecks + runtimeResult.artifacts.map { "Runtime artifact: \($0)" }
            )
        },
        macRuntime: { project in
            let runtimeResult = try await macVerifier.verify(
                projectRoot: project.rootPath,
                appName: XcodeProjectLocator.defaultSchemeName(for: project.projectName)
            )
            return PreflightSliceResult(
                findings: runtimeResult.findings,
                assistedChecks: runtimeResult.assistedChecks + runtimeResult.artifacts.map { "Runtime artifact: \($0)" }
            )
        }
    )
}

func scanStaticSources(at rootPath: String, using scanner: StaticScanner) throws -> [Finding] {
    let rootURL = URL(fileURLWithPath: rootPath, isDirectory: true)
    let enumerator = FileManager.default.enumerator(
        at: rootURL,
        includingPropertiesForKeys: [.isRegularFileKey],
        options: [.skipsHiddenFiles]
    )

    let swiftFiles = try enumerator?.compactMap { element -> URL? in
        guard let url = element as? URL, url.pathExtension == "swift" else {
            return nil
        }
        let resourceValues = try url.resourceValues(forKeys: [.isRegularFileKey])
        return resourceValues.isRegularFile == true ? url : nil
    } ?? []

    var findings: [Finding] = []
    for url in swiftFiles {
        let source = try String(contentsOf: url, encoding: .utf8)
        findings.append(contentsOf: scanner.scan(path: url.path, source: source))
    }

    return findings
}

func makeReport(from result: PreflightRunResult) -> Report {
    Report(findings: result.findings, assistedChecks: result.assistedChecks)
}

private enum CLIError: LocalizedError {
    case missingValue(flag: String)
    case unsupportedFlag(String)
    case missingReportInput
    case missingChecklistPlatform
    case invalidPlatform(String)

    var errorDescription: String? {
        switch self {
        case .missingValue(let flag):
            return "Missing value for \(flag)"
        case .unsupportedFlag(let flag):
            return "Unsupported flag \(flag)"
        case .missingReportInput:
            return "Report command requires --input <report.json>"
        case .missingChecklistPlatform:
            return "Checklists command requires --platform ios|macos"
        case .invalidPlatform(let platform):
            return "Unsupported platform \(platform). Use ios or macos."
        }
    }
}

private func loadReport(from options: CLIOptions) throws -> Report {
    guard let inputPath = options.reportInput else {
        throw CLIError.missingReportInput
    }

    let data = try Data(contentsOf: URL(fileURLWithPath: inputPath))
    return try JSONDecoder().decode(Report.self, from: data)
}

private func checklistPlatform(from options: CLIOptions) throws -> String {
    guard let platform = options.checklistPlatform else {
        throw CLIError.missingChecklistPlatform
    }

    switch platform.lowercased() {
    case "ios":
        return "ios"
    case "macos", "mac":
        return "macos"
    default:
        throw CLIError.invalidPlatform(platform)
    }
}

private func renderChecklist(for platform: String) -> String {
    let title = platform == "macos" ? "Accessibility Audit Checklist (macOS)" : "Accessibility Audit Checklist (iOS)"
    let lines = checklistItems(for: platform).map { "- \($0)" }

    return ([title] + lines).joined(separator: "\n")
}

private func renderChecklistJSON(for platform: String) throws -> String {
    let payload = ChecklistPayload(platform: platform, items: checklistItems(for: platform))
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return String(decoding: try encoder.encode(payload), as: UTF8.self)
}

private func checklistItems(for platform: String) -> [String] {
    switch platform {
    case "macos":
        return [
            "Verify keyboard-only reachability across the main window, toolbar, sidebar, and dialogs.",
            "Confirm VoiceOver announces actionable controls with distinct names and correct roles.",
            "Inspect the live accessibility hierarchy for modal focus containment and escape behavior.",
            "Check repeated controls for naming collisions that break Voice Control targeting.",
            "Review reduced motion, reduced transparency, and high-contrast affordances where applicable."
        ]
    default:
        return [
            "Verify VoiceOver focus order and announcements on each audited screen.",
            "Confirm Voice Control can uniquely target visible primary actions.",
            "Run the largest Dynamic Type category and inspect for clipping, truncation, and overlap.",
            "Check modal presentation flows for trapped focus or missing dismissal affordances.",
            "Review reduced motion and contrast-sensitive UI for accessibility regressions."
        ]
    }
}

private struct ChecklistPayload: Codable {
    let platform: String
    let items: [String]
}
