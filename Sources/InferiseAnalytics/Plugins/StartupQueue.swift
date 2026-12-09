//
//  StartupQueue.swift
//  InferiseAnalytics
//
//  Created by Brandon Sneed on 6/4/21.
//

import Foundation
import Sovran

public class StartupQueue: Plugin, Subscriber {
    static let maxSize = 1000

    @Atomic public var running: Bool = false

    public let type: PluginType = .before

    public weak var analytics: Analytics? {
        didSet {
            self.analytics?.store.subscribe(self) { [weak self] (state: System) in
                self?.runningUpdate(state: state)
            }
        }
    }

    let syncQueue = DispatchQueue(label: "startupQueue.inferise.com")
    var queuedEvents = [RawEvent]()

    required init() {}

    public func execute<T: RawEvent>(event: T?) -> T? {
        if self.running == false, let incomingEvent = event {
            // timeline hasn't started, so queue it up.
            self.syncQueue.sync {
                if self.queuedEvents.count >= Self.maxSize {
                    // if we've exceeded the max queue size start dropping events
                    self.queuedEvents.removeFirst()
                }
                self.queuedEvents.append(incomingEvent)
            }
            return nil
        }
        // the timeline has started, so let the event pass.
        return event
    }
}

extension StartupQueue {
    /// Updates the running state from ``System`` and replays queued events once running becomes `true`.
    func runningUpdate(state: System) {
        _running.set(state.running)
        if state.running {
            self.replayEvents()
        }
    }

    /// Replays all queued events into the owning ``Analytics`` instance and empties the queue.
    func replayEvents() {
        // replay the queued events to the instance of Analytics we're working with.
        self.syncQueue.sync {
            for event in self.queuedEvents {
                self.analytics?.process(event: event)
            }
            self.queuedEvents.removeAll()
        }
    }
}
