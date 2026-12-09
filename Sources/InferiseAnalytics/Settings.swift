//
//  Settings.swift
//  InferiseAnalytics
//
//  Created by Cody Garvin on 12/15/20.
//

import Foundation

public struct Settings: Codable {
    public var integrations: JSON?
    public var plan: JSON?
    public var edgeFunction: JSON?
    public var middlewareSettings: JSON?
    public var autoInstrumentation: JSON?
    public var metrics: JSON?
    public var consentSettings: JSON?

    public init(writeKey: String, apiHost: String) {
        do {
            self.integrations = try JSON([
                InferiseDestination.Constants.integrationName.rawValue: [
                    InferiseDestination.Constants.apiKey.rawValue: writeKey,
                    InferiseDestination.Constants.apiHost.rawValue: apiHost,
                ],
            ])
        } catch {
            Analytics.inferiseLog(message: "Unable to encode default integrations settings: \(error)", kind: .error)
        }
    }

    public init(writeKey: String) {
        do {
            self.integrations = try JSON([
                InferiseDestination.Constants.integrationName.rawValue: [
                    InferiseDestination.Constants.apiKey.rawValue: writeKey,
                    InferiseDestination.Constants.apiHost.rawValue: HTTPClient.getDefaultAPIHost(),
                ],
            ])
        } catch {
            Analytics.inferiseLog(message: "Unable to encode default integrations settings: \(error)", kind: .error)
        }
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.integrations = Self.decodeOptionalJSON(from: values, forKey: .integrations)
        self.plan = Self.decodeOptionalJSON(from: values, forKey: .plan)
        self.edgeFunction = Self.decodeOptionalJSON(from: values, forKey: .edgeFunction)
        self.middlewareSettings = Self.decodeOptionalJSON(from: values, forKey: .middlewareSettings)
        self.autoInstrumentation = Self.decodeOptionalJSON(from: values, forKey: .autoInstrumentation)
        self.metrics = Self.decodeOptionalJSON(from: values, forKey: .metrics)
        self.consentSettings = Self.decodeOptionalJSON(from: values, forKey: .consentSettings)
    }

    private static func decodeOptionalJSON(
        from container: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) -> JSON? {
        guard container.contains(key) else { return nil }
        do {
            return try container.decode(JSON.self, forKey: key)
        } catch {
            Analytics.inferiseLog(message: "Unable to decode settings key '\(key.rawValue)': \(error)", kind: .error)
            return nil
        }
    }

    static public func load(from url: URL?) -> Self? {
        guard let url else { return nil }
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder.default.decode(Self.self, from: data)
        } catch {
            Analytics.inferiseLog(message: "Unable to load settings from \(url): \(error)", kind: .error)
            return nil
        }
    }

    static public func load(resource: String, bundle: Bundle = Bundle.main) -> Self? {
        let url = bundle.url(forResource: resource, withExtension: nil)
        return self.load(from: url)
    }

    enum CodingKeys: String, CodingKey {
        case integrations
        case plan
        case edgeFunction
        case middlewareSettings
        case autoInstrumentation
        case metrics
        case consentSettings
    }

    /**
     * Easily retrieve settings for a specific integration name.
     *
     * - Parameter for: The string name of the integration
     * - Returns: The dictionary representing the settings for this integration as supplied by the settings endpoint
     */
    public func integrationSettings(forKey key: String) -> [String: Any]? {
        guard let settings = integrations?.dictionaryValue else { return nil }
        let result = settings[key] as? [String: Any]
        return result
    }

    public func integrationSettings<T: Decodable>(forKey key: String) -> T? {
        guard let settings = integrations?.dictionaryValue, let dict = settings[key] else { return nil }
        do {
            let jsonData = try JSONSerialization.data(withJSONObject: dict)
            return try JSONDecoder.default.decode(T.self, from: jsonData)
        } catch {
            Analytics.inferiseLog(
                message: "Unable to decode integration settings for key '\(key)': \(error)",
                kind: .error
            )
            return nil
        }
    }

    public func integrationSettings<T: Decodable>(forPlugin plugin: DestinationPlugin) -> T? {
        self.integrationSettings(forKey: plugin.key)
    }

    public func hasIntegrationSettings(forPlugin plugin: DestinationPlugin) -> Bool {
        self.hasIntegrationSettings(key: plugin.key)
    }

    public func hasIntegrationSettings(key: String) -> Bool {
        guard let settings = integrations?.dictionaryValue else { return false }
        return settings[key] != nil
    }
}

extension Settings: Equatable {
    public static func == (lhs: Settings, rhs: Settings) -> Bool {
        let left = lhs.prettyPrint()
        let right = rhs.prettyPrint()
        return left == right
    }
}

extension Analytics {
    /// Broadcasts updated settings to all registered plugins and destination child plugins.
    func update(settings: Settings) {
        apply { plugin in
            plugin.update(settings: settings, type: self.updateType(for: plugin))
            if let destPlugin = plugin as? DestinationPlugin {
                destPlugin.apply { subPlugin in
                    subPlugin.update(settings: settings, type: self.updateType(for: subPlugin))
                }
            }
        }
    }

    /// Delivers current settings to a newly added plugin if the timeline is already running.
    func updateIfNecessary(plugin: Plugin) {
        guard let system: System = store.currentState() else { return }
        // if we're already running, update has already been called for existing plugins,
        // so we just wanna call it on this one if it hasn't been done already.
        if system.running, let settings = system.settings {
            plugin.update(settings: settings, type: self.updateType(for: plugin))
        }
    }

    /// Returns `.initial` on the first update for `plugin` and `.refresh` on subsequent updates.
    func updateType(for plugin: Plugin) -> UpdateType {
        guard let system: System = store.currentState() else { return .initial }
        let alreadyInitialized = system.initializedPlugins.contains { initializedPlugin in
            plugin === initializedPlugin
        }
        if alreadyInitialized {
            return .refresh
        } else {
            store.dispatch(action: System.AddPluginToInitialized(plugin: plugin))
            return .initial
        }
    }

    /// Minimum interval in seconds between automatic settings refresh checks.
    static let checkSettingsInterval: TimeInterval = 10

    /// Triggers a settings check if the debounce interval since the last check has elapsed.
    func checkSettingsIfNeeded() {
        if Date().timeIntervalSince(lastSettingsCheck) < Self.checkSettingsInterval {
            return
        }
        self.checkSettings()
    }

    /// Fetches remote settings from the CDN and updates plugins with the latest configuration.
    func checkSettings() {
        guard tryBeginCheckingSettings() else { return }
        recordSettingsCheckTimestamp()

        #if DEBUG
            if isUnitTesting {
                // we don't really wanna wait for this network call during tests...
                // but we should make it work similarly.
                pauseEventProcessing()

                operatingMode.run(queue: DispatchQueue.main) {
                    if let state: System = self.store.currentState(), let settings = state.settings {
                        self.store.dispatch(action: System.UpdateSettingsAction(settings: settings))
                        self.update(settings: settings)
                    }
                    self.resumeEventProcessing()
                    self.endCheckingSettings()
                }

                return
            }
        #endif

        let writeKey = self.configuration.values.writeKey
        let httpClient = HTTPClient(analytics: self)

        // stop things; queue in case our settings have changed.
        pauseEventProcessing()
        httpClient.settingsFor(writeKey: writeKey) { success, settings in
            defer { self.endCheckingSettings() }

            if success, let fetchedSettings = settings {
                // put the new settings in the state store.
                // this will cause them to be cached.
                self.store.dispatch(action: System.UpdateSettingsAction(settings: fetchedSettings))
            }

            // let plugins know our current settings..
            if let state: System = self.store.currentState(), let currentSettings = state.settings {
                self.update(settings: currentSettings)
            }

            // we're good to go back to a running state.
            self.resumeEventProcessing()
        }
    }
}
