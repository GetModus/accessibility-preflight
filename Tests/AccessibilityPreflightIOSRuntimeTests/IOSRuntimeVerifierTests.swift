import XCTest
@testable import AccessibilityPreflightIOSRuntime
import AccessibilityPreflightBuild
import AccessibilityPreflightCore
import AccessibilityPreflightReport

final class IOSRuntimeVerifierTests: XCTestCase {
    func testIncludesDynamicTypeAssistedCheck() async throws {
        let result = try await IOSRuntimeVerifier(
            targetResolver: { _ in
                ResolvedBuildTarget(
                    projectName: "Enclave.xcodeproj",
                    projectPath: "/tmp/Project/Enclave.xcodeproj",
                    schemeName: "Enclave",
                    buildableName: "Enclave.app"
                )
            },
            builder: { _, _ in
                BuildResult(
                    buildPath: "/tmp/Derived/Enclave.app",
                    executablePath: "/tmp/Derived/Enclave.app/Enclave",
                    bundleIdentifier: "com.enclave.app",
                    scheme: "Enclave"
                )
            },
            simulatorBootstrap: SimulatorBootstrap(
                resolveDevice: { _ in
                    SimulatorDevice(identifier: "booted-device", name: "iPhone 17", wasBooted: true)
                },
                uninstallApp: { _, _ in },
                installApp: { _, _ in },
                terminateApp: { _, _ in },
                launchApp: { request, device in
                    SimulatorLaunchResult(
                        device: device,
                        bundleIdentifier: request.bundleIdentifier,
                        processIdentifier: "123",
                        launchOutput: "123: com.enclave.app"
                    )
                },
                contentSizeCategory: { _ in "large" },
                setContentSizeCategory: { _, _ in }
            ),
            dynamicTypePass: .init(),
            screenInspector: SimulatorScreenInspector(inspect: { _, _ in
                SimulatorScreenInspectionResult(
                    screenshotPath: "/tmp/default.png",
                    recognizedTexts: [],
                    readingOrder: [],
                    duplicateCommandNames: [],
                    truncationCandidates: [],
                    crowdedTextPairs: []
                )
            })
        ).verify(projectRoot: "/tmp/Project", simulatorID: "booted")

        XCTAssertTrue(result.assistedChecks.contains("Review Voice Control targeting for primary actions after the clean-install and relaunch sequence."))
    }

    func testSkipsReadingOrderArtifactWhenOcrIsTooSparse() async throws {
        let device = SimulatorDevice(identifier: "booted-device", name: "iPhone 17", wasBooted: true)
        let result = try await IOSRuntimeVerifier(
            targetResolver: { _ in
                ResolvedBuildTarget(
                    projectName: "Enclave.xcodeproj",
                    projectPath: "/tmp/Project/Enclave.xcodeproj",
                    schemeName: "Enclave",
                    buildableName: "Enclave.app"
                )
            },
            builder: { _, _ in
                BuildResult(
                    buildPath: "/tmp/Derived/Enclave.app",
                    executablePath: "/tmp/Derived/Enclave.app/Enclave",
                    bundleIdentifier: "com.enclave.app",
                    scheme: "Enclave"
                )
            },
            simulatorBootstrap: SimulatorBootstrap(
                resolveDevice: { _ in device },
                uninstallApp: { _, _ in },
                installApp: { _, _ in },
                terminateApp: { _, _ in },
                launchApp: { request, resolvedDevice in
                    SimulatorLaunchResult(
                        device: resolvedDevice,
                        bundleIdentifier: request.bundleIdentifier,
                        processIdentifier: "123",
                        launchOutput: "com.enclave.app: 123"
                    )
                },
                contentSizeCategory: { _ in "large" },
                setContentSizeCategory: { _, _ in }
            ),
            dynamicTypePass: .init(),
            screenInspector: SimulatorScreenInspector(inspect: { _, label in
                if label == "default" {
                    return SimulatorScreenInspectionResult(
                        screenshotPath: "/tmp/default.png",
                        recognizedTexts: ["MODUS"],
                        readingOrder: ["MODUS"],
                        duplicateCommandNames: [],
                        truncationCandidates: [],
                        crowdedTextPairs: []
                    )
                }

                return SimulatorScreenInspectionResult(
                    screenshotPath: "/tmp/dynamic.png",
                    recognizedTexts: [],
                    readingOrder: [],
                    duplicateCommandNames: [],
                    truncationCandidates: [],
                    crowdedTextPairs: []
                )
            })
        ).verify(projectRoot: "/tmp/Project", simulatorID: "booted")

        XCTAssertFalse(result.assistedChecks.contains(where: { $0.contains("Compare VoiceOver focus order against this on-screen reading order") }))
    }

    func testEmitsProvenFindingsForLaunchSequenceAndDynamicTypeSweep() async throws {
        let device = SimulatorDevice(identifier: "booted-device", name: "iPhone 17", wasBooted: true)
        let callLog = LockedCallLog()
        let verifier = IOSRuntimeVerifier(
            targetResolver: { _ in
                ResolvedBuildTarget(
                    projectName: "Enclave.xcodeproj",
                    projectPath: "/tmp/Project/Enclave.xcodeproj",
                    schemeName: "Enclave",
                    buildableName: "Enclave.app"
                )
            },
            builder: { _, _ in
                BuildResult(
                    buildPath: "/tmp/Derived/Enclave.app",
                    executablePath: "/tmp/Derived/Enclave.app/Enclave",
                    bundleIdentifier: "com.enclave.app",
                    scheme: "Enclave"
                )
            },
            simulatorBootstrap: SimulatorBootstrap(
                resolveDevice: { simulatorID in
                    XCTAssertEqual(simulatorID, "booted")
                    callLog.append("resolve:\(simulatorID)")
                    return device
                },
                uninstallApp: { bundleIdentifier, resolvedDevice in
                    XCTAssertEqual(bundleIdentifier, "com.enclave.app")
                    XCTAssertEqual(resolvedDevice, device)
                    callLog.append("uninstall:\(bundleIdentifier)")
                },
                installApp: { appPath, resolvedDevice in
                    XCTAssertEqual(appPath, "/tmp/Derived/Enclave.app")
                    XCTAssertEqual(resolvedDevice, device)
                    callLog.append("install:\(appPath)")
                },
                terminateApp: { bundleIdentifier, resolvedDevice in
                    XCTAssertEqual(bundleIdentifier, "com.enclave.app")
                    XCTAssertEqual(resolvedDevice, device)
                    callLog.append("terminate:\(bundleIdentifier)")
                },
                launchApp: { request, resolvedDevice in
                    XCTAssertEqual(request.bundleIdentifier, "com.enclave.app")
                    XCTAssertEqual(resolvedDevice, device)
                    XCTAssertEqual(request.environment["ACCESSIBILITY_PREFLIGHT_SEMANTICS"], "1")
                    XCTAssertFalse(request.environment["ACCESSIBILITY_PREFLIGHT_OUTPUT_PATH"]?.isEmpty ?? true)
                    let launchNumber = callLog.count(matchingPrefix: "launch:") + 1
                    callLog.append("launch:\(launchNumber)")
                    return SimulatorLaunchResult(
                        device: resolvedDevice,
                        bundleIdentifier: request.bundleIdentifier,
                        processIdentifier: String(100 + launchNumber),
                        launchOutput: "com.enclave.app: \(100 + launchNumber)"
                    )
                },
                contentSizeCategory: { resolvedDevice in
                    XCTAssertEqual(resolvedDevice, device)
                    callLog.append("content-size:get")
                    return "large"
                },
                setContentSizeCategory: { category, resolvedDevice in
                    XCTAssertEqual(resolvedDevice, device)
                    callLog.append("content-size:set:\(category)")
                }
            ),
            dynamicTypePass: .init(),
            screenInspector: SimulatorScreenInspector(inspect: { resolvedDevice, label in
                XCTAssertEqual(resolvedDevice, device)
                callLog.append("inspect:\(label)")
                if label == "default" {
                    return SimulatorScreenInspectionResult(
                        screenshotPath: "/tmp/default.png",
                        recognizedTexts: ["Continue", "Settings", "Continue"],
                        readingOrder: ["Continue", "Settings", "Continue"],
                        duplicateCommandNames: ["Continue"],
                        truncationCandidates: [],
                        crowdedTextPairs: []
                    )
                }

                return SimulatorScreenInspectionResult(
                    screenshotPath: "/tmp/dynamic.png",
                    recognizedTexts: ["Very long account settin…", "Permission", "Permission details"],
                    readingOrder: ["Very long account settin…", "Permission", "Permission details"],
                    duplicateCommandNames: [],
                    truncationCandidates: ["Very long account settin…"],
                    crowdedTextPairs: ["Permission <> Permission details"]
                )
            })
        )

        let result = try await verifier.verify(projectRoot: "/tmp/Project", simulatorID: "booted")

        let launchSequenceFinding = try XCTUnwrap(result.findings.first(where: { $0.title == "iOS clean-install launch sequence succeeded" }))
        XCTAssertEqual(launchSequenceFinding.confidence, Confidence.proven)
        XCTAssertTrue(launchSequenceFinding.evidence.contains("device=iPhone 17 (booted-device)"))
        XCTAssertTrue(launchSequenceFinding.evidence.contains("bundle_id=com.enclave.app"))
        XCTAssertTrue(launchSequenceFinding.evidence.contains("first_launch_pid=101"))
        XCTAssertTrue(launchSequenceFinding.evidence.contains("relaunch_pid=102"))

        let dynamicTypeFinding = try XCTUnwrap(result.findings.first(where: { $0.title == "Dynamic Type accessibility launch succeeded" }))
        XCTAssertEqual(dynamicTypeFinding.confidence, Confidence.proven)
        XCTAssertTrue(dynamicTypeFinding.evidence.contains("original_content_size=large"))
        XCTAssertTrue(dynamicTypeFinding.evidence.contains("audited_content_size=accessibility-extra-extra-extra-large"))
        XCTAssertTrue(dynamicTypeFinding.evidence.contains("dynamic_type_launch_pid=103"))
        XCTAssertTrue(dynamicTypeFinding.evidence.contains("screenshot=/tmp/dynamic.png"))

        let voiceControlFinding = try XCTUnwrap(result.findings.first(where: { $0.title == "Visible command names may be ambiguous for Voice Control" }))
        XCTAssertEqual(voiceControlFinding.confidence, Confidence.heuristic)
        XCTAssertTrue(voiceControlFinding.evidence.contains("duplicates=Continue"))
        XCTAssertTrue(voiceControlFinding.evidence.contains("screenshot=/tmp/default.png"))

        let truncationFinding = try XCTUnwrap(result.findings.first(where: { $0.title == "Text may be truncated at accessibility Dynamic Type size" }))
        XCTAssertEqual(truncationFinding.confidence, Confidence.heuristic)
        XCTAssertTrue(truncationFinding.evidence.contains("candidates=Very long account settin…"))

        let crowdedFinding = try XCTUnwrap(result.findings.first(where: { $0.title == "Text regions appear crowded at accessibility Dynamic Type size" }))
        XCTAssertEqual(crowdedFinding.confidence, Confidence.heuristic)
        XCTAssertTrue(crowdedFinding.evidence.contains("pairs=Permission <> Permission details"))

        XCTAssertTrue(result.assistedChecks.contains("Review the screens exercised at accessibility-extra-extra-extra-large for clipping, truncation, and overlap."))
        XCTAssertTrue(result.assistedChecks.contains("Compare VoiceOver focus order against this on-screen reading order: Continue -> Settings -> Continue"))
        XCTAssertEqual(
            callLog.values,
            [
                "resolve:booted",
                "terminate:com.enclave.app",
                "uninstall:com.enclave.app",
                "install:/tmp/Derived/Enclave.app",
                "launch:1",
                "terminate:com.enclave.app",
                "launch:2",
                "inspect:default",
                "content-size:get",
                "content-size:set:accessibility-extra-extra-extra-large",
                "terminate:com.enclave.app",
                "launch:3",
                "inspect:dynamic-type",
                "content-size:set:large"
            ]
        )
    }

    func testAddsAssistedFindingWhenDynamicTypeSweepCannotRun() async throws {
        let device = SimulatorDevice(identifier: "booted-device", name: "iPhone 17", wasBooted: true)
        let result = try await IOSRuntimeVerifier(
            targetResolver: { _ in
                ResolvedBuildTarget(
                    projectName: "Enclave.xcodeproj",
                    projectPath: "/tmp/Project/Enclave.xcodeproj",
                    schemeName: "Enclave",
                    buildableName: "Enclave.app"
                )
            },
            builder: { _, _ in
                BuildResult(
                    buildPath: "/tmp/Derived/Enclave.app",
                    executablePath: "/tmp/Derived/Enclave.app/Enclave",
                    bundleIdentifier: "com.enclave.app",
                    scheme: "Enclave"
                )
            },
            simulatorBootstrap: SimulatorBootstrap(
                resolveDevice: { _ in device },
                uninstallApp: { _, _ in },
                installApp: { _, _ in },
                terminateApp: { _, _ in },
                launchApp: { request, resolvedDevice in
                    SimulatorLaunchResult(
                        device: resolvedDevice,
                        bundleIdentifier: request.bundleIdentifier,
                        processIdentifier: "123",
                        launchOutput: "com.enclave.app: 123"
                    )
                },
                contentSizeCategory: { _ in
                    throw SimulatorBootstrapError.uiConfigurationFailed("unsupported")
                },
                setContentSizeCategory: { _, _ in }
            ),
            dynamicTypePass: .init(),
            screenInspector: SimulatorScreenInspector(inspect: { _, _ in
                SimulatorScreenInspectionResult(
                    screenshotPath: "/tmp/default.png",
                    recognizedTexts: [],
                    readingOrder: [],
                    duplicateCommandNames: [],
                    truncationCandidates: [],
                    crowdedTextPairs: []
                )
            })
        ).verify(projectRoot: "/tmp/Project", simulatorID: "booted")

        let finding = try XCTUnwrap(result.findings.first(where: { $0.title == "Dynamic Type sweep requires manual follow-up" }))
        XCTAssertEqual(finding.confidence, Confidence.assisted)
        XCTAssertEqual(finding.severity, Severity.warn)
    }

    func testDynamicTypePassRestoresOriginalContentSizeAfterLaunchFailure() {
        let device = SimulatorDevice(identifier: "booted-device", name: "iPhone 17", wasBooted: true)
        let callLog = LockedCallLog()
        let pass = DynamicTypePass()
        let bootstrap = SimulatorBootstrap(
            resolveDevice: { _ in device },
            uninstallApp: { _, _ in },
            installApp: { _, _ in },
            terminateApp: { _, _ in },
            launchApp: { _, _ in
                callLog.append("launch")
                throw SimulatorBootstrapError.launchFailed("boom")
            },
            contentSizeCategory: { resolvedDevice in
                XCTAssertEqual(resolvedDevice, device)
                callLog.append("content-size:get")
                return "large"
            },
            setContentSizeCategory: { category, resolvedDevice in
                XCTAssertEqual(resolvedDevice, device)
                callLog.append("content-size:set:\(category)")
            }
        )

        let result = pass.run(bundleIdentifier: "com.enclave.app", on: device, using: bootstrap)

        guard case .skipped(let reason) = result else {
            return XCTFail("Expected dynamic type pass to skip after launch failure")
        }

        XCTAssertTrue(reason.contains("boom"))
        XCTAssertEqual(
            callLog.values,
            [
                "content-size:get",
                "content-size:set:accessibility-extra-extra-extra-large",
                "launch",
                "content-size:set:large"
            ]
        )
    }

    func testDynamicTypePassRestoresOriginalContentSizeAfterAuditedWorkFailure() {
        let device = SimulatorDevice(identifier: "booted-device", name: "iPhone 17", wasBooted: true)
        let callLog = LockedCallLog()
        let pass = DynamicTypePass()
        let bootstrap = SimulatorBootstrap(
            resolveDevice: { _ in device },
            uninstallApp: { _, _ in },
            installApp: { _, _ in },
            terminateApp: { _, _ in },
            launchApp: { _, _ in
                callLog.append("launch")
                return SimulatorLaunchResult(
                    device: device,
                    bundleIdentifier: "com.enclave.app",
                    processIdentifier: "123",
                    launchOutput: "com.enclave.app: 123"
                )
            },
            contentSizeCategory: { resolvedDevice in
                XCTAssertEqual(resolvedDevice, device)
                callLog.append("content-size:get")
                return "large"
            },
            setContentSizeCategory: { category, resolvedDevice in
                XCTAssertEqual(resolvedDevice, device)
                callLog.append("content-size:set:\(category)")
            }
        )

        let result = pass.run(bundleIdentifier: "com.enclave.app", on: device, using: bootstrap) {
            callLog.append("audited-work")
            throw SimulatorBootstrapError.uiConfigurationFailed("inspection failed")
        }

        guard case .skipped(let reason) = result else {
            return XCTFail("Expected dynamic type pass to skip after audited work failure")
        }

        XCTAssertTrue(reason.contains("inspection failed"))
        XCTAssertEqual(
            callLog.values,
            [
                "content-size:get",
                "content-size:set:accessibility-extra-extra-extra-large",
                "launch",
                "audited-work",
                "content-size:set:large"
            ]
        )
    }

    func testSimulatorBootstrapLaunchIncludesEnvironmentArgumentsAndParsesPid() throws {
        let deviceListJSON = """
        {
          "devices": {
            "com.apple.CoreSimulator.SimRuntime.iOS-26-4": [
              {
                "name": "iPhone 17",
                "udid": "booted-device",
                "state": "Booted",
                "isAvailable": true
              }
            ]
          }
        }
        """
        let bootstrap = SimulatorBootstrap(commandRunner: { invocation in
            switch invocation.arguments.joined(separator: " ") {
            case let arguments where arguments.contains("simctl list devices available -j"):
                return CommandResult(stdout: deviceListJSON, stderr: "", exitCode: 0)
            case let arguments where arguments.contains("simctl launch booted-device --env ACCESSIBILITY_PREFLIGHT_OUTPUT_PATH /tmp/snapshot.json --env ACCESSIBILITY_PREFLIGHT_SEMANTICS 1 com.enclave.app"):
                return CommandResult(stdout: "com.enclave.app: 99450\n", stderr: "", exitCode: 0)
            default:
                return CommandResult(stdout: "", stderr: "", exitCode: 0)
            }
        })

        let device = try bootstrap.resolveDevice(simulatorID: "booted")
        let launch = try bootstrap.launchApp(
            request: SimulatorLaunchRequest(
                bundleIdentifier: "com.enclave.app",
                environment: [
                    "ACCESSIBILITY_PREFLIGHT_SEMANTICS": "1",
                    "ACCESSIBILITY_PREFLIGHT_OUTPUT_PATH": "/tmp/snapshot.json"
                ]
            ),
            on: device
        )

        XCTAssertEqual(launch.processIdentifier, "99450")
    }

    func testSimulatorBootstrapDefaultDeviceResolutionIsStable() throws {
        let deviceListJSON = """
        {
          "devices": {
            "com.apple.CoreSimulator.SimRuntime.iOS-99-1": [
              {
                "name": "iPhone 18",
                "udid": "booted-device-18",
                "state": "Booted",
                "isAvailable": true
              }
            ],
            "com.apple.CoreSimulator.SimRuntime.iOS-26-4": [
              {
                "name": "iPhone 17",
                "udid": "booted-device-17",
                "state": "Booted",
                "isAvailable": true
              }
            ]
          }
        }
        """
        let bootstrap = SimulatorBootstrap(commandRunner: { invocation in
            switch invocation.arguments.joined(separator: " ") {
            case let arguments where arguments.contains("simctl list devices available -j"):
                return CommandResult(stdout: deviceListJSON, stderr: "", exitCode: 0)
            default:
                return CommandResult(stdout: "", stderr: "", exitCode: 0)
            }
        })

        let first = try bootstrap.resolveDevice(simulatorID: "")
        let second = try bootstrap.resolveDevice(simulatorID: "booted")

        XCTAssertEqual(first.identifier, "booted-device-17")
        XCTAssertEqual(second.identifier, "booted-device-17")
    }

    func testRuntimeVerifierLaunchesWithSemanticEnvironmentVariables() async throws {
        let device = SimulatorDevice(identifier: "booted-device", name: "iPhone 17", wasBooted: true)
        let launchEnvironments = LockedLaunchEnvironments()

        _ = try await IOSRuntimeVerifier(
            targetResolver: { _ in
                ResolvedBuildTarget(
                    projectName: "Enclave.xcodeproj",
                    projectPath: "/tmp/Project/Enclave.xcodeproj",
                    schemeName: "Enclave",
                    buildableName: "Enclave.app"
                )
            },
            builder: { _, _ in
                BuildResult(
                    buildPath: "/tmp/Derived/Enclave.app",
                    executablePath: "/tmp/Derived/Enclave.app/Enclave",
                    bundleIdentifier: "com.enclave.app",
                    scheme: "Enclave"
                )
            },
            simulatorBootstrap: SimulatorBootstrap(
                resolveDevice: { _ in device },
                uninstallApp: { _, _ in },
                installApp: { _, _ in },
                terminateApp: { _, _ in },
                launchApp: { request, resolvedDevice in
                    launchEnvironments.append(request.environment)
                    return SimulatorLaunchResult(
                        device: resolvedDevice,
                        bundleIdentifier: request.bundleIdentifier,
                        processIdentifier: "123",
                        launchOutput: "com.enclave.app: 123"
                    )
                },
                contentSizeCategory: { _ in "large" },
                setContentSizeCategory: { _, _ in }
            ),
            dynamicTypePass: .init(),
            screenInspector: SimulatorScreenInspector(inspect: { _, _ in
                SimulatorScreenInspectionResult(
                    screenshotPath: "/tmp/default.png",
                    recognizedTexts: [],
                    readingOrder: [],
                    duplicateCommandNames: [],
                    truncationCandidates: [],
                    crowdedTextPairs: []
                )
            })
        ).verify(projectRoot: "/tmp/Project", simulatorID: "booted")

        let environments = launchEnvironments.values
        XCTAssertEqual(environments.count, 3)
        for environment in environments {
            XCTAssertEqual(environment["ACCESSIBILITY_PREFLIGHT_SEMANTICS"], "1")
            XCTAssertFalse(environment["ACCESSIBILITY_PREFLIGHT_OUTPUT_PATH"]?.isEmpty ?? true)
        }
    }

    func testInstalledSemanticSnapshotAddsAppSemanticEvidence() async throws {
        let device = SimulatorDevice(identifier: "booted-device", name: "iPhone 17", wasBooted: true)
        let snapshotURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("json")

        let verifier = IOSRuntimeVerifier(
            targetResolver: { _ in
                ResolvedBuildTarget(
                    projectName: "HomeFrontMobile.xcodeproj",
                    projectPath: "/tmp/Project/HomeFrontMobile.xcodeproj",
                    schemeName: "HomeFrontMobile",
                    buildableName: "HomeFrontMobile.app"
                )
            },
            builder: { _, _ in
                BuildResult(
                    buildPath: "/tmp/Derived/HomeFrontMobile.app",
                    executablePath: "/tmp/Derived/HomeFrontMobile.app/HomeFrontMobile",
                    bundleIdentifier: "com.modus.homefront",
                    scheme: "HomeFrontMobile"
                )
            },
            simulatorBootstrap: SimulatorBootstrap(
                resolveDevice: { _ in device },
                uninstallApp: { _, _ in },
                installApp: { _, _ in },
                terminateApp: { _, _ in },
                launchApp: { request, resolvedDevice in
                    if let outputPath = request.environment["ACCESSIBILITY_PREFLIGHT_OUTPUT_PATH"] {
                        let snapshot = AppSemanticSnapshot(
                            appID: "com.modus.homefront",
                            platform: "ios",
                            screenID: "dashboard",
                            selectedSection: "Dashboard",
                            primaryActions: ["Dashboard", "Protection"],
                            statusSummaries: ["Score 92", "DNS Protection On"],
                            visibleLabels: ["HomeFront", "Security score"],
                            interruptionState: "none",
                            buildScheme: "HomeFrontMobile",
                            capturedAt: ISO8601DateFormatter().date(from: "2026-04-20T12:00:00Z")!
                        )
                        let encoder = JSONEncoder()
                        encoder.dateEncodingStrategy = .iso8601
                        try encoder.encode(snapshot).write(to: URL(fileURLWithPath: outputPath))
                    }

                    return SimulatorLaunchResult(
                        device: resolvedDevice,
                        bundleIdentifier: request.bundleIdentifier,
                        processIdentifier: "123",
                        launchOutput: "com.modus.homefront: 123"
                    )
                },
                contentSizeCategory: { _ in "large" },
                setContentSizeCategory: { _, _ in }
            ),
            dynamicTypePass: .init(),
            screenInspector: SimulatorScreenInspector(inspect: { _, _ in
                SimulatorScreenInspectionResult(
                    screenshotPath: "/tmp/default.png",
                    recognizedTexts: ["Dashboard", "Protection"],
                    readingOrder: ["Dashboard", "Protection"],
                    duplicateCommandNames: [],
                    truncationCandidates: [],
                    crowdedTextPairs: []
                )
            }),
            semanticIntegrationAdvisor: { _, _, _ in
                SemanticIntegrationAdvice(status: .installed, warningText: "", artifactPath: nil)
            },
            semanticSnapshotReader: SemanticSnapshotReader()
        )

        let result = try await verifier.verify(
            projectRoot: "/tmp/Project",
            simulatorID: "booted",
            semanticSnapshotOverridePath: snapshotURL.path
        )

        let semanticFinding = try XCTUnwrap(result.findings.first(where: { $0.verifiedBy == "app_semantic" }))
        XCTAssertEqual(semanticFinding.severity, .info)
        XCTAssertTrue(semanticFinding.evidence.contains("screen_id=dashboard"))
        XCTAssertTrue(semanticFinding.evidence.contains("selected_section=Dashboard"))
        XCTAssertTrue(semanticFinding.evidence.contains("snapshot_path=\(snapshotURL.path)"))
        XCTAssertTrue(result.assistedChecks.contains("Review app-declared primary actions during VoiceOver and Voice Control checks: Dashboard, Protection"))
    }

    func testMissingSemanticIntegrationEmitsWarningWithoutFailingAudit() async throws {
        let device = SimulatorDevice(identifier: "booted-device", name: "iPhone 17", wasBooted: true)
        let verifier = IOSRuntimeVerifier(
            targetResolver: { _ in
                ResolvedBuildTarget(
                    projectName: "Enclave.xcodeproj",
                    projectPath: "/tmp/Project/Enclave.xcodeproj",
                    schemeName: "Enclave",
                    buildableName: "Enclave.app"
                )
            },
            builder: { _, _ in
                BuildResult(
                    buildPath: "/tmp/Derived/Enclave.app",
                    executablePath: "/tmp/Derived/Enclave.app/Enclave",
                    bundleIdentifier: "com.enclave.app",
                    scheme: "Enclave"
                )
            },
            simulatorBootstrap: SimulatorBootstrap(
                resolveDevice: { _ in device },
                uninstallApp: { _, _ in },
                installApp: { _, _ in },
                terminateApp: { _, _ in },
                launchApp: { request, resolvedDevice in
                    SimulatorLaunchResult(
                        device: resolvedDevice,
                        bundleIdentifier: request.bundleIdentifier,
                        processIdentifier: "123",
                        launchOutput: "com.enclave.app: 123"
                    )
                },
                contentSizeCategory: { _ in "large" },
                setContentSizeCategory: { _, _ in }
            ),
            dynamicTypePass: .init(),
            screenInspector: SimulatorScreenInspector(inspect: { _, _ in
                SimulatorScreenInspectionResult(
                    screenshotPath: "/tmp/default.png",
                    recognizedTexts: [],
                    readingOrder: [],
                    duplicateCommandNames: [],
                    truncationCandidates: [],
                    crowdedTextPairs: []
                )
            }),
            semanticIntegrationAdvisor: { _, _, _ in
                SemanticIntegrationAdvice(
                    status: .missing,
                    warningText: "Semantic integration is optional and no app code was changed automatically.",
                    artifactPath: "/tmp/.accessibility-preflight/semantic-integration/enclave"
                )
            },
            semanticSnapshotReader: SemanticSnapshotReader()
        )

        let result = try await verifier.verify(projectRoot: "/tmp/Project", simulatorID: "booted")

        let warningFinding = try XCTUnwrap(result.findings.first(where: { $0.title.contains("semantic integration") }))
        XCTAssertEqual(warningFinding.severity, .warn)
        XCTAssertEqual(warningFinding.verifiedBy, "runtime")
        XCTAssertTrue(warningFinding.detail.contains("no app code was changed automatically"))
        XCTAssertTrue(warningFinding.evidence.contains("artifact_path=/tmp/.accessibility-preflight/semantic-integration/enclave"))
        XCTAssertFalse(result.findings.contains(where: { $0.severity == .critical }))
    }

    func testInvalidSemanticSnapshotFallsBackToOcrRuntimeFindings() async throws {
        let device = SimulatorDevice(identifier: "booted-device", name: "iPhone 17", wasBooted: true)
        let snapshotURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("json")

        let verifier = IOSRuntimeVerifier(
            targetResolver: { _ in
                ResolvedBuildTarget(
                    projectName: "Enclave.xcodeproj",
                    projectPath: "/tmp/Project/Enclave.xcodeproj",
                    schemeName: "Enclave",
                    buildableName: "Enclave.app"
                )
            },
            builder: { _, _ in
                BuildResult(
                    buildPath: "/tmp/Derived/Enclave.app",
                    executablePath: "/tmp/Derived/Enclave.app/Enclave",
                    bundleIdentifier: "com.enclave.app",
                    scheme: "Enclave"
                )
            },
            simulatorBootstrap: SimulatorBootstrap(
                resolveDevice: { _ in device },
                uninstallApp: { _, _ in },
                installApp: { _, _ in },
                terminateApp: { _, _ in },
                launchApp: { request, resolvedDevice in
                    if let outputPath = request.environment["ACCESSIBILITY_PREFLIGHT_OUTPUT_PATH"] {
                        try "{not-json".write(to: URL(fileURLWithPath: outputPath), atomically: true, encoding: .utf8)
                    }

                    return SimulatorLaunchResult(
                        device: resolvedDevice,
                        bundleIdentifier: request.bundleIdentifier,
                        processIdentifier: "123",
                        launchOutput: "com.enclave.app: 123"
                    )
                },
                contentSizeCategory: { _ in "large" },
                setContentSizeCategory: { _, _ in }
            ),
            dynamicTypePass: .init(),
            screenInspector: SimulatorScreenInspector(inspect: { _, label in
                if label == "default" {
                    return SimulatorScreenInspectionResult(
                        screenshotPath: "/tmp/default.png",
                        recognizedTexts: ["Continue", "Continue"],
                        readingOrder: ["Continue", "Continue"],
                        duplicateCommandNames: ["Continue"],
                        truncationCandidates: [],
                        crowdedTextPairs: []
                    )
                }

                return SimulatorScreenInspectionResult(
                    screenshotPath: "/tmp/dynamic.png",
                    recognizedTexts: [],
                    readingOrder: [],
                    duplicateCommandNames: [],
                    truncationCandidates: [],
                    crowdedTextPairs: []
                )
            }),
            semanticIntegrationAdvisor: { _, _, _ in
                SemanticIntegrationAdvice(status: .installed, warningText: "", artifactPath: nil)
            },
            semanticSnapshotReader: SemanticSnapshotReader()
        )

        let result = try await verifier.verify(
            projectRoot: "/tmp/Project",
            simulatorID: "booted",
            semanticSnapshotOverridePath: snapshotURL.path
        )

        XCTAssertNotNil(result.findings.first(where: { $0.title == "Visible command names may be ambiguous for Voice Control" }))
        XCTAssertFalse(result.findings.contains(where: { $0.verifiedBy == "app_semantic" }))
    }
}

private final class LockedCallLog {
    private let lock = NSLock()
    private var storage: [String] = []

    func append(_ value: String) {
        lock.lock()
        storage.append(value)
        lock.unlock()
    }

    var values: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func count(matchingPrefix prefix: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return storage.filter { $0.hasPrefix(prefix) }.count
    }
}

private final class LockedLaunchEnvironments {
    private let lock = NSLock()
    private var storage: [[String: String]] = []

    func append(_ value: [String: String]) {
        lock.lock()
        storage.append(value)
        lock.unlock()
    }

    var values: [[String: String]] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
