//
//  PrivacyGuardPluginTests.swift
//  InferiseAnalytics-Tests
//

import XCTest
@testable import InferiseAnalytics

final class PrivacyGuardPluginTests: XCTestCase {
    /// Safe interaction metadata passes through untouched with zero violations.
    func testSafeInteractionPropertiesPassThrough() throws {
        var violations: [PrivacyGuardPlugin.Violation] = []
        let guardPlugin = PrivacyGuardPlugin(assertInDebug: false) { violations.append($0) }
        let output = OutputReaderPlugin()

        let analytics = self.makeAnalytics(plugins: [guardPlugin, output])
        analytics.track(name: "Workspace Opened", properties: [
            "source": "launcher",
            "projectCount": 3,
            "agentKinds": ["claude", "codex"],
            "connectionCount": 2,
            "workflowCount": 1,
            "taskCount": 4,
            "planCount": 2,
            "promptCount": 5,
            "responseLatencyMs": 320,
            "intercomEnabled": true,
            "remoteEnabled": false,
            "workspaceHash": "a1b2c3d4e5f60718",
        ])

        let tracked = try XCTUnwrap(output.lastEvent as? TrackEvent)
        let props = try XCTUnwrap(tracked.properties?.dictionaryValue)
        XCTAssertTrue(violations.isEmpty)
        XCTAssertEqual(props["source"] as? String, "launcher")
        XCTAssertEqual(props["projectCount"] as? Int, 3)
        XCTAssertEqual(props["promptCount"] as? Int, 5)
        XCTAssertEqual(props["responseLatencyMs"] as? Int, 320)
        XCTAssertEqual(props["intercomEnabled"] as? Bool, true)
        XCTAssertEqual(props["workspaceHash"] as? String, "a1b2c3d4e5f60718")
        XCTAssertEqual(props["agentKinds"] as? [String], ["claude", "codex"])
    }

    /// Exact denied keys (including prompt text and prompt length) are stripped regardless of type.
    func testExactDeniedKeysAreStripped() throws {
        var violations: [PrivacyGuardPlugin.Violation] = []
        let guardPlugin = PrivacyGuardPlugin(assertInDebug: false) { violations.append($0) }
        let output = OutputReaderPlugin()

        let analytics = self.makeAnalytics(plugins: [guardPlugin, output])
        analytics.track(name: "Turn Sent", properties: [
            "mode": "plan",
            "prompt": "Fix the login bug",
            "promptLength": 17,
            "charCount": 17,
            "text": "raw text",
            "workspaceName": "secret-project",
            "path": "relative/secret",
            "email": "user@example.com",
        ])

        let tracked = try XCTUnwrap(output.lastEvent as? TrackEvent)
        let props = try XCTUnwrap(tracked.properties?.dictionaryValue)
        XCTAssertEqual(Array(props.keys), ["mode"])
        XCTAssertEqual(props["mode"] as? String, "plan")
        XCTAssertEqual(violations.count, 7)
        XCTAssertTrue(violations.allSatisfy { $0.reason == .deniedKey })
        // Ensure diagnostic descriptions never echo offending user text.
        for violation in violations {
            XCTAssertFalse(violation.description.contains("Fix the login bug"))
            XCTAssertFalse(violation.description.contains("secret-project"))
        }
    }

    /// Denied key fragments strip string and container values while allowing safe numeric counts.
    func testDeniedKeyFragmentsStripStringsAndNestedContainers() throws {
        var violations: [PrivacyGuardPlugin.Violation] = []
        let guardPlugin = PrivacyGuardPlugin(assertInDebug: false) { violations.append($0) }
        let output = OutputReaderPlugin()

        let analytics = self.makeAnalytics(plugins: [guardPlugin, output])
        analytics.track(name: "Intercom Ask Completed", properties: [
            "outcome": "answered",
            "userPrompt": "Please inspect billing",
            "assistantResponse": "Here is the diff",
            "errorMessage": "failed to connect",
            "rawTranscript": ["turn 1", "turn 2"],
            "nested": [
                "safeFlag": true,
                "customBody": "secret payload",
            ],
        ])

        let tracked = try XCTUnwrap(output.lastEvent as? TrackEvent)
        let props = try XCTUnwrap(tracked.properties?.dictionaryValue)
        XCTAssertEqual(props["outcome"] as? String, "answered")
        XCTAssertNil(props["userPrompt"])
        XCTAssertNil(props["assistantResponse"])
        XCTAssertNil(props["errorMessage"])
        XCTAssertNil(props["rawTranscript"])

        let nested = try XCTUnwrap(props["nested"] as? [String: Any])
        XCTAssertEqual(nested["safeFlag"] as? Bool, true)
        XCTAssertNil(nested["customBody"])

        XCTAssertEqual(violations.count, 5)
        XCTAssertTrue(violations.allSatisfy { $0.reason == .deniedKeyFragment })
    }

    /// Filesystem paths, `file://` URLs, multiline text, and oversized strings are stripped on any key.
    func testPathLikeMultilineAndOversizedStringsAreStripped() throws {
        var violations: [PrivacyGuardPlugin.Violation] = []
        let guardPlugin = PrivacyGuardPlugin(maxStringLength: 32, assertInDebug: false) { violations.append($0) }
        let output = OutputReaderPlugin()

        let analytics = self.makeAnalytics(plugins: [guardPlugin, output])
        analytics.track(name: "Custom Event", properties: [
            "safeEnum": "manual",
            "macPath": "/Users/alice/Developer/app",
            "homePath": "~/Projects/secret",
            "fileURL": "file:///Users/alice/notes.md",
            "winPath": "C:\\Users\\alice\\repo",
            "multiline": "line one\nline two",
            "tooLong": String(repeating: "a", count: 33),
            "arrayWithPath": ["ok", "/Users/alice/leak", "alsoOk"],
        ])

        let tracked = try XCTUnwrap(output.lastEvent as? TrackEvent)
        let props = try XCTUnwrap(tracked.properties?.dictionaryValue)
        XCTAssertEqual(props["safeEnum"] as? String, "manual")
        XCTAssertNil(props["macPath"])
        XCTAssertNil(props["homePath"])
        XCTAssertNil(props["fileURL"])
        XCTAssertNil(props["winPath"])
        XCTAssertNil(props["multiline"])
        XCTAssertNil(props["tooLong"])
        XCTAssertEqual(props["arrayWithPath"] as? [String], ["ok", "alsoOk"])

        let reasonsByKeyPath = Dictionary(uniqueKeysWithValues: violations.map { ($0.keyPath, $0.reason) })
        XCTAssertEqual(reasonsByKeyPath["properties.macPath"], .pathLikeString)
        XCTAssertEqual(reasonsByKeyPath["properties.homePath"], .pathLikeString)
        XCTAssertEqual(reasonsByKeyPath["properties.fileURL"], .pathLikeString)
        XCTAssertEqual(reasonsByKeyPath["properties.winPath"], .pathLikeString)
        XCTAssertEqual(reasonsByKeyPath["properties.multiline"], .multilineString)
        XCTAssertEqual(reasonsByKeyPath["properties.tooLong"], .oversizedString)
        XCTAssertEqual(reasonsByKeyPath["properties.arrayWithPath[1]"], .pathLikeString)
    }

    /// Screen events are sanitized using the same rules as track events.
    func testScreenEventsAreSanitized() throws {
        var violations: [PrivacyGuardPlugin.Violation] = []
        let guardPlugin = PrivacyGuardPlugin(assertInDebug: false) { violations.append($0) }
        let output = OutputReaderPlugin()

        let analytics = self.makeAnalytics(plugins: [guardPlugin, output])
        analytics.screen(title: "ProjectChat", properties: [
            "surface": "mobile",
            "prompt": "do not send",
        ])

        let screen = try XCTUnwrap(output.lastEvent as? ScreenEvent)
        let props = try XCTUnwrap(screen.properties?.dictionaryValue)
        XCTAssertEqual(screen.name, "ProjectChat")
        XCTAssertEqual(props["surface"] as? String, "mobile")
        XCTAssertNil(props["prompt"])
        XCTAssertEqual(violations, [
            PrivacyGuardPlugin.Violation(
                eventName: "ProjectChat",
                keyPath: "properties.prompt",
                reason: .deniedKey
            ),
        ])
    }

    /// Identify/group traits are preserved by default and sanitized when `sanitizeTraits` is enabled.
    func testTraitsSanitizationIsOptIn() throws {
        let defaultGuard = PrivacyGuardPlugin(assertInDebug: false)
        let defaultOutput = OutputReaderPlugin()
        let defaultAnalytics = self.makeAnalytics(plugins: [defaultGuard, defaultOutput])
        defaultAnalytics.identify(userId: "user-1", traits: ["email": "a@example.com", "tier": "pro"])

        let defaultIdentify = try XCTUnwrap(defaultOutput.lastEvent as? IdentifyEvent)
        XCTAssertEqual(defaultIdentify.traits?.dictionaryValue?["email"] as? String, "a@example.com")

        var strictViolations: [PrivacyGuardPlugin.Violation] = []
        let strictGuard = PrivacyGuardPlugin(sanitizeTraits: true, assertInDebug: false) {
            strictViolations.append($0)
        }
        let strictOutput = OutputReaderPlugin()
        let strictAnalytics = self.makeAnalytics(plugins: [strictGuard, strictOutput])
        strictAnalytics.identify(userId: "user-2", traits: ["email": "a@example.com", "tier": "pro"])
        strictAnalytics.group(groupId: "team-1", traits: ["workspaceName": "Internal", "seatCount": 5])

        let strictGroup = try XCTUnwrap(strictOutput.lastEvent as? GroupEvent)
        XCTAssertNil(strictGroup.traits?.dictionaryValue?["workspaceName"])
        XCTAssertEqual(strictGroup.traits?.dictionaryValue?["seatCount"] as? Int, 5)
        XCTAssertEqual(strictViolations.count, 2)
    }

    /// Explicitly allowlisted keys bypass key and fragment denylists while still checking string hygiene.
    func testAllowedKeysOverrideKeyDenylist() throws {
        var violations: [PrivacyGuardPlugin.Violation] = []
        let guardPlugin = PrivacyGuardPlugin(
            allowedKeys: ["templateDescription"],
            assertInDebug: false
        ) { violations.append($0) }
        let output = OutputReaderPlugin()

        let analytics = self.makeAnalytics(plugins: [guardPlugin, output])
        analytics.track(name: "Workflow Applied", properties: [
            "templateDescription": "builtin_ci_check",
        ])

        let tracked = try XCTUnwrap(output.lastEvent as? TrackEvent)
        XCTAssertEqual(tracked.properties?.dictionaryValue?["templateDescription"] as? String, "builtin_ci_check")
        XCTAssertTrue(violations.isEmpty)
    }

    // MARK: - Helpers

    private func makeAnalytics(plugins: [Plugin]) -> Analytics {
        let configuration = Configuration(writeKey: uniqueWriteKey())
            .setTrackedApplicationLifecycleEvents(.none)
            .operatingMode(.synchronous)
            .storageMode(.memory(50))
            .flushInterval(9999)
            .flushAt(9999)
            .blockNetworkEgress()
        let analytics = Analytics(configuration: configuration)
        for plugin in plugins {
            analytics.add(plugin: plugin)
        }
        waitUntilStarted(analytics: analytics)
        return analytics
    }
}
