//
//  Analytics.swift
//  InferiseAnalytics
//
//  Created by Brandon Sneed on 11/17/20.
//

import Foundation
import Sovran

// MARK: - Base Setup

/// Primary entry point for capturing, enriching, batching, and delivering analytics events.
public class Analytics {
    /// Active configuration stored in the internal state store.
    var configuration: Configuration {
        if let system: System = self.store.currentState() {
            return system.configuration
        }
        return self.initialConfiguration
    }

    /// Fallback copy of the configuration supplied at initialization.
    private let initialConfiguration: Configuration

    /// Internal Sovran state store coordinating system and user state.
    var store: Store

    /// Persistence layer backing queued events and user metadata.
    var storage: Storage

    /// Enables or disables debug logging to trace data moving through the SDK.
    public static var debugLogsEnabled: Bool = false

    /// Ordered plugin execution timeline for incoming events.
    public var timeline: Timeline

    /// Sentinel write key used when returning an inert shared instance before initialization.
    static let deadInstance: String = "DEADINSTANCE"

    /// Weak reference to the first initialized analytics instance returned by ``shared()``.
    static weak var firstInstance: Analytics?

    /// Write keys currently owned by live ``Analytics`` instances.
    @Atomic static var activeWriteKeys = [String]()

    /// Timestamp of the last settings fetch attempt.
    @Atomic var lastSettingsCheck: Date = .distantPast

    /// Indicates whether a settings fetch is currently in flight.
    @Atomic var isCheckingSettings: Bool = false

    /// Records when the most recent settings fetch began.
    /// - Parameter date: Timestamp to store.
    func recordSettingsCheckTimestamp(_ date: Date = Date()) {
        _lastSettingsCheck.set(date)
    }

    /// Atomically transitions ``isCheckingSettings`` from `false` to `true`.
    /// - Returns: `true` if the caller acquired the settings-check slot.
    func tryBeginCheckingSettings() -> Bool {
        var didBegin = false
        _isCheckingSettings.mutate { flag in
            if !flag {
                flag = true
                didBegin = true
            }
        }
        return didBegin
    }

    /// Marks the active settings fetch as finished.
    func endCheckingSettings() {
        _isCheckingSettings.set(false)
    }

    /// Checks whether a write key is currently owned by another active ``Analytics`` instance.
    /// - Parameter writeKey: Write key to check.
    /// - Returns: `true` if already active.
    static func isActiveWriteKey(_ writeKey: String) -> Bool {
        self.activeWriteKeys.contains(writeKey)
    }

    /// Registers a write key as active.
    /// - Parameter writeKey: Write key to add.
    static func addActiveWriteKey(_ writeKey: String) {
        _activeWriteKeys.mutate { keys in
            keys.append(writeKey)
        }
    }

    /// Unregisters a write key when an ``Analytics`` instance deinitializes.
    /// - Parameter writeKey: Write key to remove.
    static func removeActiveWriteKey(_ writeKey: String) {
        _activeWriteKeys.mutate { keys in
            keys.removeAll { key in
                writeKey == key
            }
        }
    }

    /// Timer used by ``WaitingPlugin`` coordination to force startup if a plugin stalls.
    var processingTimer: DispatchWorkItem?

    /// Returns the first live ``Analytics`` instance created, or an inert fallback instance.
    /// - Returns: The first live ``Analytics`` instance, or a dead instance if none exists.
    public static func shared() -> Analytics {
        if let existing = firstInstance {
            if existing.isDead == false {
                return existing
            }
        }

        #if DEBUG
            if isUnitTesting == false {
                assertionFailure("An instance of Analytics does not exist!")
            }
        #endif

        return Analytics(configuration: Configuration(writeKey: self.deadInstance))
    }

    /// Initializes an ``Analytics`` instance with the supplied configuration.
    /// - Parameter configuration: Configuration controlling write key, storage, batching, and transport.
    public init(configuration: Configuration) {
        if Self.isActiveWriteKey(configuration.values.writeKey) {
            // If you're hitting this in testing, it could be a memory leak, or something async is still running
            // and holding a reference. You can use XCTest.waitUntilFinished(...) to wait for things to complete.
            fatalError("Cannot initialize multiple instances of Analytics with the same write key")
        } else {
            Self.addActiveWriteKey(configuration.values.writeKey)
        }

        self.initialConfiguration = configuration
        self.store = Store()
        self.storage = Storage(
            store: self.store,
            writeKey: configuration.values.writeKey,
            storageMode: configuration.values.storageMode,
            operatingMode: configuration.values.operatingMode
        )
        self.timeline = Timeline()

        // Provide default state
        self.store.provide(state: System.defaultState(configuration: configuration, from: self.storage))
        self.store.provide(
            state: UserInfo.defaultState(
                from: self.storage,
                anonIdGenerator: configuration.values.anonymousIdGenerator
            )
        )

        self.storage.analytics = self

        self.checkSharedInstance()

        // Get everything running
        platformStartup()
    }

    deinit {
        Self.removeActiveWriteKey(configuration.values.writeKey)
    }

    /// Applies raw event metadata, routes the event through the timeline, and evaluates flush policies.
    /// - Parameters:
    ///   - incomingEvent: Raw event to process.
    ///   - enrichments: Optional per-event enrichment closures.
    func process<E: RawEvent>(incomingEvent: E, enrichments: [EnrichmentClosure]? = nil) {
        guard self.enabled == true else { return }
        let event = incomingEvent.applyRawEventData(store: self.store, enrichments: enrichments)

        _ = self.timeline.process(incomingEvent: event)

        let flushPolicies = self.configuration.values.flushPolicies

        var shouldFlush = false
        for policy in flushPolicies {
            policy.updateState(event: event)
            if policy.shouldFlush() {
                shouldFlush = true
                break
            }
        }
        if shouldFlush {
            for flushPolicy in flushPolicies {
                flushPolicy.reset()
            }
            self.flush()
        }
    }

    /// Processes a pre-populated raw event through the timeline.
    /// - Parameter event: Event conforming to ``RawEvent`` to replay or route.
    public func process(event: RawEvent) {
        guard self.enabled == true else { return }
        switch event {
        case let trackEvent as TrackEvent:
            self.timeline.process(incomingEvent: trackEvent)
        case let identifyEvent as IdentifyEvent:
            self.timeline.process(incomingEvent: identifyEvent)
        case let screenEvent as ScreenEvent:
            self.timeline.process(incomingEvent: screenEvent)
        case let groupEvent as GroupEvent:
            self.timeline.process(incomingEvent: groupEvent)
        case let aliasEvent as AliasEvent:
            self.timeline.process(incomingEvent: aliasEvent)
        default:
            break
        }
    }
}

// MARK: - System Modifiers

extension Analytics {
    /// Enables or disables analytics event capture.
    public var enabled: Bool {
        get {
            if let system: System = store.currentState() {
                return system.enabled
            }
            return false
        }
        set(value) {
            self.store.dispatch(action: System.ToggleEnabledAction(enabled: value))
        }
    }

    /// Returns the write key in use for this instance.
    public var writeKey: String {
        self.configuration.values.writeKey
    }

    /// Returns the anonymous ID currently in use.
    public var anonymousId: String {
        if let userInfo: UserInfo = store.currentState() {
            return userInfo.anonymousId
        }
        return ""
    }

    /// Returns the user ID specified in the last `identify` call.
    public var userId: String? {
        if let userInfo: UserInfo = store.currentState() {
            return userInfo.userId
        }
        return nil
    }

    /// Returns the operating mode configured for this instance.
    public var operatingMode: OperatingMode {
        self.configuration.values.operatingMode
    }

    /// Adjusts the flush interval after initialization.
    public var flushInterval: TimeInterval {
        get {
            self.configuration.values.flushInterval
        }
        set(value) {
            if let state: System = store.currentState() {
                let config = state.configuration.flushInterval(value)
                self.store.dispatch(action: System.UpdateConfigurationAction(configuration: config))
            }
        }
    }

    /// Adjusts the event count threshold that triggers an automatic flush.
    public var flushAt: Int {
        get {
            self.configuration.values.flushAt
        }
        set(value) {
            if let state: System = store.currentState() {
                let config = state.configuration.flushAt(value)
                self.store.dispatch(action: System.UpdateConfigurationAction(configuration: config))
            }
        }
    }

    /// Returns a list of currently active flush policies.
    public var flushPolicies: [FlushPolicy] {
        self.configuration.values.flushPolicies
    }

    /// Returns the traits specified in the last `identify` call decoded to `T`.
    /// - Returns: Decoded traits object, or `nil` if unavailable.
    public func traits<T: Decodable>() -> T? {
        if let userInfo: UserInfo = store.currentState() {
            return userInfo.traits.codableValue()
        }
        return nil
    }

    /// Returns the traits specified in the last `identify` call as a dictionary.
    /// - Returns: Traits dictionary, or `nil` if unavailable.
    public func traits() -> [String: Any]? {
        if let userInfo: UserInfo = store.currentState() {
            return userInfo.traits.dictionaryValue
        }
        return nil
    }

    /// Flushes queued events to the ingest API and notifies all plugins.
    /// - Parameter completion: Optional closure invoked when all flush operations finish.
    public func flush(completion: (() -> Void)? = nil) {
        guard self.enabled == true else {
            completion?()
            return
        }

        let completionGroup = CompletionGroup(queue: configuration.values.flushQueue)
        apply { plugin in
            completionGroup.add { group in
                if let flushable = plugin as? FlushCompletion {
                    flushable.flush(group: group)
                } else if let eventPlugin = plugin as? EventPlugin {
                    group.enter()
                    eventPlugin.flush()
                    group.leave()
                }
            }
        }

        completionGroup.run(mode: self.operatingMode) {
            completion?()
        }
    }

    /// Resets user identity, traits, anonymous ID, and plugin state.
    public func reset() {
        self.store.dispatch(action: UserInfo.ResetAction())
        apply { plugin in
            if let eventPlugin = plugin as? EventPlugin {
                eventPlugin.reset()
            }
        }
    }

    /// Subscribes to ``UserInfo`` state changes.
    /// - Parameter handler: Closure called on the main queue with updated ``UserInfo``.
    /// - Returns: Subscription ID that can be passed to ``unsubscribe(_:)``.
    @discardableResult
    public func subscribeToUserInfo(handler: @escaping (UserInfo) -> Void) -> Int {
        self.store.subscribe(self, initialState: true, queue: .main) { (state: UserInfo) in
            handler(state)
        }
    }

    /// Unsubscribes a previously registered state observer.
    /// - Parameter id: Subscription ID returned from a subscribe call.
    public func unsubscribe(_ id: Int) {
        self.store.unsubscribe(identifier: id)
    }

    /// Returns the version of this library in `"MAJOR.MINOR.PATCH"` format.
    /// - Returns: Semantic version string.
    public func version() -> String {
        Self.version()
    }

    /// Returns the version of this library in `"MAJOR.MINOR.PATCH"` format.
    /// - Returns: Semantic version string.
    public static func version() -> String {
        packageVersion
    }
}
