//
//  FlushPolicy.swift
//
//
//  Created by Alan Charles on 3/21/23.
//

import Foundation

public protocol FlushPolicy: AnyObject {
    var analytics: Analytics? { get set }
    func configure(analytics: Analytics)
    func shouldFlush() -> Bool
    func updateState(event: RawEvent)
    func reset()
}

extension Analytics {
    /// Registers and configures a new flush policy on this analytics instance.
    /// - Parameter flushPolicy: Policy instance to append to the active flush policies.
    public func add(flushPolicy: FlushPolicy) {
        guard let state: System = store.currentState() else { return }
        let config = state.configuration
        var policies = config.values.flushPolicies
        policies.append(flushPolicy)
        config.flushPolicies(policies)
        store.dispatch(action: System.UpdateConfigurationAction(configuration: config))

        flushPolicy.configure(analytics: self)
    }

    /// Removes a specific flush policy instance from this analytics instance.
    /// - Parameter flushPolicy: Policy instance to remove (matched by identity).
    public func remove(flushPolicy: FlushPolicy) {
        guard let state: System = store.currentState() else { return }
        let config = state.configuration
        let policies = config.values.flushPolicies.filter { policy in
            flushPolicy !== policy
        }
        config.flushPolicies(policies)
        store.dispatch(action: System.UpdateConfigurationAction(configuration: config))
    }

    /// Removes all registered flush policies of the specified type.
    /// - Parameter flushPolicy: Policy type to remove.
    public func remove<T: FlushPolicy>(flushPolicy: T.Type) {
        guard let state: System = store.currentState() else { return }
        let config = state.configuration
        let policies = config.values.flushPolicies.filter { policy in
            !(policy is T)
        }
        config.flushPolicies(policies)
        store.dispatch(action: System.UpdateConfigurationAction(configuration: config))
    }

    /// Removes every registered flush policy from this analytics instance.
    public func removeAllFlushPolicies() {
        guard let state: System = store.currentState() else { return }
        let config = state.configuration
        config.flushPolicies([])
        store.dispatch(action: System.UpdateConfigurationAction(configuration: config))
    }

    /// Finds the first registered flush policy matching the specified type.
    /// - Parameter flushPolicy: Policy type to look up.
    /// - Returns: The first matching ``FlushPolicy``, or `nil` if none is registered.
    public func find<T: FlushPolicy>(flushPolicy: T.Type) -> FlushPolicy? {
        guard let state: System = store.currentState() else { return nil }
        let config = state.configuration
        let found = config.values.flushPolicies.filter { policy in
            policy is T
        }
        return found.first
    }
}
