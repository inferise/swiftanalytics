//
//  Plugins.swift
//  InferiseAnalytics
//
//  Created by Brandon Sneed on 12/3/20.
//

import Foundation

/**
 PluginType specifies where in the chain a given plugin is to be executed.
 */
public enum PluginType: Int, CaseIterable {
    /// Executed before event processing begins.
    case before
    /// Executed as the first level of event processing.
    case enrichment
    /// Executed as events begin to pass off to destinations.
    case destination
    /// Executed after all event processing is completed.  This can be used to perform cleanup operations, etc.
    case after
    /// Executed only when called manually, such as Logging.
    case utility
}

/// Indicates whether a settings update is the first delivery or a subsequent refresh.
public enum UpdateType {
    /// Initial settings update delivered when a plugin is first configured.
    case initial
    /// Subsequent settings update triggered after initial configuration.
    case refresh
}

public protocol Plugin: AnyObject {
    var type: PluginType { get }
    var analytics: Analytics? { get set }

    func configure(analytics: Analytics)
    func update(settings: Settings, type: UpdateType)
    func execute<T: RawEvent>(event: T?) -> T?
    func shutdown()
}

public protocol EventPlugin: Plugin {
    func identify(event: IdentifyEvent) -> IdentifyEvent?
    func track(event: TrackEvent) -> TrackEvent?
    func group(event: GroupEvent) -> GroupEvent?
    func alias(event: AliasEvent) -> AliasEvent?
    func screen(event: ScreenEvent) -> ScreenEvent?
    func reset()
    func flush()
}

public protocol DestinationPlugin: EventPlugin {
    var key: String { get }
    var timeline: Timeline { get }
    func add(plugin: Plugin) -> Plugin
    func apply(closure: (Plugin) -> Void)
    func remove(plugin: Plugin)
}

public protocol UtilityPlugin: EventPlugin {}

/// Protocol adopted by plugins that report their SDK or integration version.
public protocol VersionedPlugin {
    /// Returns the semantic version string of the plugin.
    static func version() -> String
}

/// Protocol adopted by plugins that support flushing with a `DispatchGroup` completion signal.
public protocol FlushCompletion {
    /// Flushes pending work and balances `group.enter()`/`group.leave()` before returning.
    func flush(group: DispatchGroup)
}

/// For internal platform-specific bits
protocol PlatformPlugin: Plugin {}

/// Closure that inspects, transforms, or drops an event during enrichment.
public typealias EnrichmentClosure = (_ event: RawEvent?) -> RawEvent?
public class ClosureEnrichment: Plugin {
    public var type: PluginType = .enrichment
    public weak var analytics: Analytics?

    let closure: EnrichmentClosure

    init(closure: @escaping EnrichmentClosure) {
        self.closure = closure
    }

    public func execute<T: RawEvent>(event: T?) -> T? {
        self.closure(event) as? T
    }
}

// MARK: - Plugin instance helpers

extension Plugin {
    /// Attaches the owning ``Analytics`` instance to this plugin.
    public func configure(analytics: Analytics) {
        self.analytics = analytics
    }
}

// MARK: - Adding/Removing Plugins

extension DestinationPlugin {
    /// Attaches the owning ``Analytics`` instance to this destination and all of its child plugins.
    public func configure(analytics: Analytics) {
        self.analytics = analytics
        self.apply { plugin in
            plugin.configure(analytics: analytics)
        }
    }

    /**
     Applies the supplied closure to the currently loaded set of plugins.

     - Parameter closure: A closure that takes an plugin to be operated on as a parameter.

     */
    public func apply(closure: (Plugin) -> Void) {
        timeline.apply(closure)
    }

    /**
     Adds a new plugin to the currently loaded set.

     - Parameter plugin: The plugin to be added.
     - Returns: Returns the supplied plugin.

     */
    @discardableResult
    public func add(plugin: Plugin) -> Plugin {
        if let analytics = self.analytics {
            plugin.configure(analytics: analytics)
            if let waiting = plugin as? WaitingPlugin {
                analytics.pauseEventProcessing(plugin: waiting)
            }
        }
        timeline.add(plugin: plugin)
        analytics?.updateIfNecessary(plugin: plugin)
        return plugin
    }

    /**
     Adds a new enrichment to the currently loaded set of plugins.

     - Parameter enrichment: The enrichment closure to be added.
     - Returns: Returns the the generated plugin.

     */
    @discardableResult
    public func add(enrichment: @escaping EnrichmentClosure) -> Plugin {
        let plugin = ClosureEnrichment(closure: enrichment)
        if let analytics = self.analytics {
            plugin.configure(analytics: analytics)
        }
        timeline.add(plugin: plugin)
        return plugin
    }

    /**
     Removes and unloads plugins with a matching name from the system.

     - Parameter pluginName: An plugin name.
     */
    public func remove(plugin: Plugin) {
        timeline.remove(plugin: plugin)
    }

    /// Returns the first registered child plugin matching `pluginType`, if any.
    public func find<T: Plugin>(pluginType: T.Type) -> T? {
        timeline.find(pluginType: pluginType)
    }

    /// Returns all registered child plugins matching `pluginType`.
    public func findAll<T: Plugin>(pluginType: T.Type) -> [T]? {
        timeline.findAll(pluginType: pluginType)
    }
}

extension Analytics {
    /**
     Applies the supplied closure to the currently loaded set of plugins.
     NOTE: This does not apply to plugins contained within DestinationPlugins.

     - Parameter closure: A closure that takes an plugin to be operated on as a parameter.

     */
    public func apply(closure: (Plugin) -> Void) {
        timeline.apply(closure)
    }

    /**
     Adds a new plugin to the currently loaded set.

     - Parameter plugin: The plugin to be added.
     - Returns: Returns the name of the supplied plugin.

     */
    @discardableResult
    public func add(plugin: Plugin) -> Plugin {
        plugin.configure(analytics: self)
        if let waiting = plugin as? WaitingPlugin {
            pauseEventProcessing(plugin: waiting)
        }
        timeline.add(plugin: plugin)
        updateIfNecessary(plugin: plugin)
        return plugin
    }

    /**
     Adds a new enrichment to the currently loaded set of plugins.

     - Parameter enrichment: The enrichment closure to be added.
     - Returns: Returns the the generated plugin.

     */
    @discardableResult
    public func add(enrichment: @escaping EnrichmentClosure) -> Plugin {
        let plugin = ClosureEnrichment(closure: enrichment)
        plugin.configure(analytics: self)
        timeline.add(plugin: plugin)
        return plugin
    }

    /**
     Removes and unloads plugins with a matching name from the system.

     - Parameter pluginName: An plugin name.
     */
    public func remove(plugin: Plugin) {
        timeline.remove(plugin: plugin)
    }

    /// Returns the first registered plugin matching `pluginType`, if any.
    public func find<T: Plugin>(pluginType: T.Type) -> T? {
        timeline.find(pluginType: pluginType)
    }

    /// Returns all registered plugins matching `pluginType`.
    public func findAll<T: Plugin>(pluginType: T.Type) -> [T]? {
        timeline.findAll(pluginType: pluginType)
    }

    /// Returns the registered ``DestinationPlugin`` matching `key`, if any.
    public func find(key: String) -> DestinationPlugin? {
        timeline.find(key: key)
    }
}
