//
//  State.swift
//  InferiseAnalytics
//
//  Created by Brandon Sneed on 12/1/20.
//

import Foundation
import Sovran

// MARK: - System (Overall)

struct System: State {
    let configuration: Configuration
    let settings: Settings?
    let running: Bool
    let enabled: Bool
    let initializedPlugins: [Plugin]
    let waitingPlugins: [Plugin]

    struct UpdateSettingsAction: Action {
        let settings: Settings

        func reduce(state: System) -> System {
            let result = System(
                configuration: state.configuration,
                settings: self.settings,
                running: state.running,
                enabled: state.enabled,
                initializedPlugins: state.initializedPlugins,
                waitingPlugins: state.waitingPlugins
            )
            return result
        }
    }

    struct ToggleRunningAction: Action {
        let running: Bool

        func reduce(state: System) -> System {
            var desiredRunning = self.running

            if desiredRunning == true && !state.waitingPlugins.isEmpty {
                desiredRunning = false
            }

            return System(
                configuration: state.configuration,
                settings: state.settings,
                running: desiredRunning,
                enabled: state.enabled,
                initializedPlugins: state.initializedPlugins,
                waitingPlugins: state.waitingPlugins
            )
        }
    }

    struct ForceRunningAction: Action {
        func reduce(state: System) -> System {
            System(
                configuration: state.configuration,
                settings: state.settings,
                running: true,
                enabled: state.enabled,
                initializedPlugins: state.initializedPlugins,
                waitingPlugins: state.waitingPlugins
            )
        }
    }

    struct ToggleEnabledAction: Action {
        let enabled: Bool

        func reduce(state: System) -> System {
            System(
                configuration: state.configuration,
                settings: state.settings,
                running: state.running,
                enabled: self.enabled,
                initializedPlugins: state.initializedPlugins,
                waitingPlugins: state.waitingPlugins
            )
        }
    }

    struct UpdateConfigurationAction: Action {
        let configuration: Configuration

        func reduce(state: System) -> System {
            System(
                configuration: self.configuration,
                settings: state.settings,
                running: state.running,
                enabled: state.enabled,
                initializedPlugins: state.initializedPlugins,
                waitingPlugins: state.waitingPlugins
            )
        }
    }

    struct AddDestinationToSettingsAction: Action {
        let key: String

        func reduce(state: System) -> System {
            var settings = state.settings
            if var integrations = settings?.integrations?.dictionaryValue {
                integrations[self.key] = true
                do {
                    settings?.integrations = try JSON(integrations)
                } catch {
                    Analytics.inferiseLog(
                        message: "Unable to encode integrations JSON for '\(self.key)': \(error)",
                        kind: .error
                    )
                }
            }
            return System(
                configuration: state.configuration,
                settings: settings,
                running: state.running,
                enabled: state.enabled,
                initializedPlugins: state.initializedPlugins,
                waitingPlugins: state.waitingPlugins
            )
        }
    }

    struct AddPluginToInitialized: Action {
        let plugin: Plugin

        func reduce(state: System) -> System {
            var initializedPlugins = state.initializedPlugins
            if !initializedPlugins.contains(where: { existingPlugin in
                plugin === existingPlugin
            }) {
                initializedPlugins.append(self.plugin)
            }
            return System(
                configuration: state.configuration,
                settings: state.settings,
                running: state.running,
                enabled: state.enabled,
                initializedPlugins: initializedPlugins,
                waitingPlugins: state.waitingPlugins
            )
        }
    }

    struct AddWaitingPlugin: Action {
        let plugin: Plugin

        func reduce(state: System) -> System {
            var waitingPlugins = state.waitingPlugins
            if !waitingPlugins.contains(where: { existingPlugin in
                plugin === existingPlugin
            }) {
                waitingPlugins.append(self.plugin)
            }
            return System(
                configuration: state.configuration,
                settings: state.settings,
                running: state.running,
                enabled: state.enabled,
                initializedPlugins: state.initializedPlugins,
                waitingPlugins: waitingPlugins
            )
        }
    }

    struct RemoveWaitingPlugin: Action {
        let plugin: Plugin

        func reduce(state: System) -> System {
            var waitingPlugins = state.waitingPlugins
            waitingPlugins.removeAll { existingPlugin in
                self.plugin === existingPlugin
            }

            return System(
                configuration: state.configuration,
                settings: state.settings,
                running: state.running,
                enabled: state.enabled,
                initializedPlugins: state.initializedPlugins,
                waitingPlugins: waitingPlugins
            )
        }
    }
}

// MARK: - User information

public struct UserInfo: Codable, State {
    public let anonymousId: String
    public let userId: String?
    public let traits: JSON
    public let referrer: URL?

    @Noncodable var anonIdGenerator: AnonymousIdGenerator?
}

extension UserInfo {
    struct ResetAction: Action {
        func reduce(state: UserInfo) -> UserInfo {
            let anonId: String = if let id = state.anonIdGenerator?.newAnonymousId() {
                id
            } else {
                UUID().uuidString
            }
            return UserInfo(anonymousId: anonId, userId: nil, traits: .object([:]), referrer: nil, anonIdGenerator: state.anonIdGenerator)
        }
    }

    struct SetUserIdAction: Action {
        let userId: String

        func reduce(state: UserInfo) -> UserInfo {
            UserInfo(anonymousId: state.anonymousId, userId: self.userId, traits: state.traits, referrer: state.referrer, anonIdGenerator: state.anonIdGenerator)
        }
    }

    struct SetTraitsAction: Action {
        let traits: JSON?

        func reduce(state: UserInfo) -> UserInfo {
            UserInfo(anonymousId: state.anonymousId, userId: state.userId, traits: self.traits ?? .object([:]), referrer: state.referrer, anonIdGenerator: state.anonIdGenerator)
        }
    }

    struct SetUserIdAndTraitsAction: Action {
        let userId: String?
        let traits: JSON?

        func reduce(state: UserInfo) -> UserInfo {
            UserInfo(anonymousId: state.anonymousId, userId: self.userId, traits: self.traits ?? .object([:]), referrer: state.referrer, anonIdGenerator: state.anonIdGenerator)
        }
    }

    struct SetReferrerAction: Action {
        let url: URL

        func reduce(state: UserInfo) -> UserInfo {
            UserInfo(anonymousId: state.anonymousId, userId: state.userId, traits: state.traits, referrer: self.url, anonIdGenerator: state.anonIdGenerator)
        }
    }
}

// MARK: - Default State Setup

extension System {
    /// Builds the initial ``System`` state using cached or default settings from `configuration`.
    static func defaultState(configuration: Configuration, from storage: Storage) -> System {
        var settings: Settings? = storage.read(.settings)
        if settings == nil {
            if let defaults = configuration.values.defaultSettings {
                settings = defaults
            } else {
                settings = Settings(writeKey: configuration.values.writeKey, apiHost: HTTPClient.getDefaultAPIHost())
            }
        }
        return System(
            configuration: configuration,
            settings: settings,
            running: false,
            enabled: true,
            initializedPlugins: [Plugin](),
            waitingPlugins: [WaitingPlugin]()
        )
    }
}

extension UserInfo {
    /// Builds the initial ``UserInfo`` state from persisted storage, generating an anonymous ID if absent.
    static func defaultState(from storage: Storage, anonIdGenerator: AnonymousIdGenerator) -> UserInfo {
        let userId: String? = storage.read(.userId)
        let traits: JSON = storage.read(.traits) ?? .object([:])
        let anonymousId: String = if let existingId: String = storage.read(.anonymousId) {
            existingId
        } else {
            anonIdGenerator.newAnonymousId()
        }
        return UserInfo(anonymousId: anonymousId, userId: userId, traits: traits, referrer: nil, anonIdGenerator: anonIdGenerator)
    }
}
