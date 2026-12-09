//
//  Timeline.swift
//  InferiseAnalytics
//
//  Created by Brandon Sneed on 12/1/20.
//

import Foundation
import Sovran

// MARK: - Main Timeline

/// Coordinates ordered execution of plugins across the event processing lifecycle.
public class Timeline {
    /// Mediators storing registered plugins grouped by ``PluginType``.
    let plugins: [PluginType: Mediator]

    /// Creates an empty timeline with a mediator for each ``PluginType``.
    public init() {
        self.plugins = [
            .before: Mediator(),
            .enrichment: Mediator(),
            .destination: Mediator(),
            .after: Mediator(),
            .utility: Mediator(),
        ]
    }

    /// Runs `incomingEvent` sequentially through `.before`, `.enrichment`, `.destination`, and `.after` plugins.
    @discardableResult
    func process<E: RawEvent>(incomingEvent: E) -> E? {
        // apply .before and .enrichment types first ...
        let beforeResult = self.applyPlugins(type: .before, event: incomingEvent)
        // .enrichment here is akin to source middleware in the old analytics-ios.
        var enrichmentResult = self.applyPlugins(type: .enrichment, event: beforeResult)

        if let enrichments = enrichmentResult?.enrichments {
            for closure in enrichments {
                if let result = closure(enrichmentResult) as? E {
                    enrichmentResult = result
                } else {
                    Analytics.reportInternalError(AnalyticsError.enrichmentError("The given enrichment attempted to change the event type!"))
                }
            }
        }

        // once the event enters a destination, we don't want
        // to know about changes that happen there. those changes
        // are to only be received by the destination.
        _ = self.applyPlugins(type: .destination, event: enrichmentResult)

        // apply .after plugins ...
        let afterResult = self.applyPlugins(type: .after, event: enrichmentResult)

        return afterResult
    }

    /// helper method used by DestinationPlugins and Timeline
    func applyPlugins<E: RawEvent>(type: PluginType, event: E?) -> E? {
        var result: E? = event
        if let mediator = plugins[type], let currentEvent = event {
            result = mediator.execute(event: currentEvent)
        }
        return result
    }
}

/// Thread-safe container that executes a list of plugins for a single ``PluginType`` stage.
class Mediator {
    /// @Atomic serializes reads and writes to the plugin array. The
    /// wrappedValue getter (used when iterating `plugins`) acquires the
    /// lock, returns a CoW snapshot, and releases. Mutations go through
    /// `mutate` so the check/update happens in a single critical section.
    /// Callers must not invoke Plugin code from inside a `mutate` closure.
    @Atomic var plugins = [Plugin]()

    /// Appends `plugin` to this mediator's plugin list.
    func add(plugin: Plugin) {
        _plugins.mutate { $0.append(plugin) }
    }

    /// Removes `plugin` from this mediator's plugin list.
    func remove(plugin: Plugin) {
        _plugins.mutate { $0.removeAll { $0 === plugin } }
    }

    /// Executes each plugin in sequence against `event`, returning the transformed event or `nil` if dropped.
    func execute<T: RawEvent>(event: T) -> T? {
        var result: T? = event

        // Swift evaluates the sequence expression once, so the @Atomic
        // getter fires a single time here — one acquire, one CoW copy,
        // release — and the loop body iterates the snapshot lock-free.
        for plugin in self.plugins {
            if let currentEvent = result {
                // Drop the event return because we don't care about the
                // final result.
                if plugin is DestinationPlugin {
                    _ = plugin.execute(event: currentEvent)
                } else {
                    result = plugin.execute(event: currentEvent)
                }
            }
        }

        return result
    }
}

// MARK: - Plugin Support

extension Timeline {
    /// Applies `closure` to every registered plugin and recursively to destination child plugins.
    func apply(_ closure: (Plugin) -> Void) {
        for type in PluginType.allCases {
            if let mediator = plugins[type] {
                for plugin in mediator.plugins {
                    closure(plugin)
                    if let destPlugin = plugin as? DestinationPlugin {
                        destPlugin.apply(closure: closure)
                    }
                }
            }
        }
    }

    /// Registers `plugin` in the mediator corresponding to its ``Plugin/type``.
    func add(plugin: Plugin) {
        if let mediator = plugins[plugin.type] {
            mediator.add(plugin: plugin)
        }
    }

    /// Shuts down and removes all occurrences of `plugin` across all timeline stages.
    func remove(plugin: Plugin) {
        // remove all plugins with this name in every category
        for type in PluginType.allCases {
            if let mediator = plugins[type] {
                let toRemove = mediator.plugins.filter { storedPlugin -> Bool in
                    return plugin === storedPlugin
                }
                for plugin in toRemove {
                    plugin.shutdown()
                    mediator.remove(plugin: plugin)
                }
            }
        }
    }

    /// Returns the first registered plugin matching `pluginType`, if any.
    func find<T: Plugin>(pluginType: T.Type) -> T? {
        var found = [Plugin]()
        for type in PluginType.allCases {
            if let mediator = plugins[type] {
                found.append(contentsOf: mediator.plugins.filter { plugin -> Bool in
                    return plugin is T
                })
            }
        }
        return found.first as? T
    }

    /// Returns all registered plugins matching `pluginType`.
    func findAll<T: Plugin>(pluginType: T.Type) -> [T]? {
        var found = [Plugin]()
        for type in PluginType.allCases {
            if let mediator = plugins[type] {
                found.append(contentsOf: mediator.plugins.filter { plugin -> Bool in
                    return plugin is T
                })
            }
        }
        return found as? [T]
    }

    /// Returns the registered ``DestinationPlugin`` matching `key`, if any.
    func find(key: String) -> DestinationPlugin? {
        var found = [Plugin]()
        if let mediator = plugins[.destination] {
            found.append(contentsOf: mediator.plugins.filter { plugin in
                guard let destinationPlugin = plugin as? DestinationPlugin else { return false }
                return destinationPlugin.key == key
            })
        }
        return found.first as? DestinationPlugin
    }
}

// MARK: - Plugin Timeline Execution

extension Plugin {
    /// Default no-op execution that passes `event` through unmodified.
    public func execute<T: RawEvent>(event: T?) -> T? {
        // do nothing.
        event
    }

    /// Default no-op settings update handler.
    public func update(settings: Settings, type: UpdateType) {
        // do nothing by default, user can override.
    }

    /// Default no-op shutdown handler invoked when the plugin is removed.
    public func shutdown() {
        // do nothing by default, user can override.
    }
}

extension EventPlugin {
    /// Dispatches `event` to the corresponding typed ``EventPlugin`` handler method.
    public func execute<T: RawEvent>(event: T?) -> T? {
        var result: T? = event
        switch result {
        case let identifyEvent as IdentifyEvent:
            result = self.identify(event: identifyEvent) as? T
        case let trackEvent as TrackEvent:
            result = self.track(event: trackEvent) as? T
        case let screenEvent as ScreenEvent:
            result = self.screen(event: screenEvent) as? T
        case let aliasEvent as AliasEvent:
            result = self.alias(event: aliasEvent) as? T
        case let groupEvent as GroupEvent:
            result = self.group(event: groupEvent) as? T
        default:
            break
        }
        return result
    }

    /// Default implementations that forward the event. This gives plugin
    /// implementors the chance to interject on an event.
    public func identify(event: IdentifyEvent) -> IdentifyEvent? {
        event
    }

    /// Default pass-through handler for ``TrackEvent``.
    public func track(event: TrackEvent) -> TrackEvent? {
        event
    }

    /// Default pass-through handler for ``ScreenEvent``.
    public func screen(event: ScreenEvent) -> ScreenEvent? {
        event
    }

    /// Default pass-through handler for ``GroupEvent``.
    public func group(event: GroupEvent) -> GroupEvent? {
        event
    }

    /// Default pass-through handler for ``AliasEvent``.
    public func alias(event: AliasEvent) -> AliasEvent? {
        event
    }

    /// Default no-op flush handler.
    public func flush() {}
    /// Default no-op reset handler.
    public func reset() {}
}

// MARK: - Destination Timeline

extension DestinationPlugin {
    /// Processes `event` through this destination's own timeline if enabled.
    public func execute<T: RawEvent>(event: T?) -> T? {
        var result: T? = event
        if let currentEvent = result {
            result = self.process(incomingEvent: currentEvent)
        }
        return result
    }

    /// Returns whether this destination is enabled in both remote settings and the event's `integrations` map.
    func isDestinationEnabled(event: RawEvent) -> Bool {
        var customerDisabled = false
        if let disabled: Bool = event.integrations?.value(forKeyPath: JSONKeyPath(self.key)), disabled == false {
            customerDisabled = true
        }

        var hasSettings = false
        if let settings = analytics?.settings() {
            hasSettings = settings.hasIntegrationSettings(forPlugin: self)
        }

        return hasSettings == true && customerDisabled == false
    }

    /// Runs `incomingEvent` through this destination's `.before`, `.enrichment`, typed handler, and `.after` stages.
    func process<E: RawEvent>(incomingEvent: E) -> E? {
        // This will process plugins (think destination middleware) that are tied
        // to this destination.

        var result: E?

        if self.isDestinationEnabled(event: incomingEvent) {
            // apply .before and .enrichment types first ...
            let beforeResult = timeline.applyPlugins(type: .before, event: incomingEvent)
            let enrichmentResult = timeline.applyPlugins(type: .enrichment, event: beforeResult)

            // now we execute any overrides we may have made.  basically, the idea is to take an
            // incoming event, like identify, and map it to whatever is appropriate for this destination.
            var destinationResult: E?
            switch enrichmentResult {
            case let identifyEvent as IdentifyEvent:
                destinationResult = identify(event: identifyEvent) as? E
            case let trackEvent as TrackEvent:
                destinationResult = track(event: trackEvent) as? E
            case let screenEvent as ScreenEvent:
                destinationResult = screen(event: screenEvent) as? E
            case let groupEvent as GroupEvent:
                destinationResult = group(event: groupEvent) as? E
            case let aliasEvent as AliasEvent:
                destinationResult = alias(event: aliasEvent) as? E
            default:
                break
            }

            // apply .after plugins ...
            result = timeline.applyPlugins(type: .after, event: destinationResult)
        }

        return result
    }
}
