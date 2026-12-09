//
//  Analytics+Utilities.swift
//  InferiseAnalytics
//

import Foundation
import Sovran

extension Analytics {
    /// Manually retrieves the settings supplied by the settings endpoint.
    /// - Returns: Active ``Settings`` object, or `nil` if not yet loaded.
    public func settings() -> Settings? {
        var settings: Settings?
        if let system: System = store.currentState() {
            settings = system.settings
        }
        return settings
    }

    /// Manually enables a destination plugin that is not listed in the remote settings payload.
    /// - Parameter plugin: Destination plugin to mark enabled.
    public func manuallyEnableDestination(plugin: DestinationPlugin) {
        self.store.dispatch(action: System.AddDestinationToSettingsAction(key: plugin.key))
    }
}

extension Analytics {
    /// Indicates whether any events are still pending upload.
    public var hasUnsentEvents: Bool {
        if let inferiseDest = self.find(pluginType: InferiseDestination.self) {
            if inferiseDest.pendingUploads > 0 {
                return true
            }
            if inferiseDest.eventCount > 0 {
                return true
            }
        }

        return self.storage.dataStore.hasData
    }

    /// Provides a list of finished, unsent event batch file URLs.
    public var pendingUploads: [URL]? {
        self.storage.read(Storage.Constants.events)?.dataFiles
    }

    /// Purges all pending event upload files from storage.
    public func purgeStorage() {
        self.storage.dataStore.reset()
    }

    /// Purges a single pending event upload file from storage.
    /// - Parameter fileURL: File URL to remove if it is currently queued.
    public func purgeStorage(fileURL: URL) {
        guard let dataFiles = storage.read(Storage.Constants.events)?.dataFiles else { return }
        if dataFiles.contains(fileURL) {
            do {
                try FileManager.default.removeItem(at: fileURL)
            } catch {
                Self.inferiseLog(
                    message: "Unable to remove storage file at \(fileURL.path): \(error)",
                    kind: .warning
                )
            }
        }
    }

    /// Blocks the current run loop until startup completes and queued startup events begin processing.
    public func waitUntilStarted() {
        if let startupQueue = find(pluginType: StartupQueue.self) {
            while startupQueue.running != true {
                RunLoop.main.run(until: Date.distantPast)
            }
        }
    }
}

extension Analytics {
    /// Records an opened URL and notifies plugins conforming to `OpeningURLs`.
    /// - Parameters:
    ///   - url: Opened deep-link URL.
    ///   - options: Optional encodable metadata dictionary associated with the URL open event.
    public func openURL<T: Encodable>(_ url: URL, options: T? = nil) {
        let jsonProperties: JSON
        do {
            jsonProperties = try JSON(with: options)
        } catch {
            Self.inferiseLog(message: "Unable to encode openURL options: \(error)", kind: .error)
            return
        }
        guard let dict = jsonProperties.dictionaryValue else { return }
        self.openURL(url, options: dict)
    }

    /// Records an opened URL and notifies plugins conforming to `OpeningURLs`.
    /// - Parameters:
    ///   - url: Opened deep-link URL.
    ///   - options: Metadata dictionary associated with the URL open event.
    public func openURL(_ url: URL, options: [String: Any] = [:]) {
        self.store.dispatch(action: UserInfo.SetReferrerAction(url: url))

        apply { plugin in
            if let urlPlugin = plugin as? OpeningURLs {
                urlPlugin.openURL(url, options: options)
            }
        }

        var jsonProperties: JSON?
        do {
            let json = try JSON(options)
            do {
                jsonProperties = try json.add(value: url.absoluteString, forKey: "url")
            } catch {
                jsonProperties = json
            }
        } catch {
            do {
                jsonProperties = try JSON(["url": url.absoluteString])
            } catch {
                Self.inferiseLog(message: "Unable to serialize openURL payload: \(error)", kind: .error)
            }
        }
        track(name: "Deep Link Opened", properties: jsonProperties)
    }
}

// MARK: - Internal Lifecycle Helpers

extension Analytics {
    /// Registers this instance as ``firstInstance`` if no live instance is currently registered.
    func checkSharedInstance() {
        if let firstInstance = Self.firstInstance {
            if firstInstance.isDead {
                Self.firstInstance = self
            }
        }
        if Self.firstInstance == nil {
            Self.firstInstance = self
        }
    }

    /// Indicates whether this instance is the sentinel dead instance.
    var isDead: Bool {
        self.configuration.values.writeKey == Self.deadInstance
    }
}

// MARK: - Operating Mode Scheduling

extension OperatingMode {
    /// Dispatches work according to the configured operating mode.
    /// - Parameters:
    ///   - queue: Target dispatch queue for asynchronous mode.
    ///   - task: Work closure to execute.
    func run(queue: DispatchQueue, task: @escaping () -> Void) {
        switch self {
        case .asynchronous:
            queue.async {
                task()
            }
        case .synchronous:
            let workItem = DispatchWorkItem(block: task)
            Self.defaultQueue.asyncAndWait(execute: workItem)
        }
    }
}
