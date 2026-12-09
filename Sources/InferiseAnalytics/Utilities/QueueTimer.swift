//
//  QueueTimer.swift
//  InferiseAnalytics
//
//  Created by Brandon Sneed on 6/16/21.
//

import Foundation

/// Repeating `DispatchSourceTimer` wrapper supporting safe suspend and resume transitions.
class QueueTimer {
    /// Execution state of the underlying dispatch timer.
    enum State {
        /// Timer is currently paused and will not fire.
        case suspended
        /// Timer is actively scheduled and firing on its interval.
        case resumed
    }

    /// Interval in seconds between timer firings.
    let interval: TimeInterval
    /// Underlying Grand Central Dispatch timer source.
    let timer: DispatchSourceTimer
    /// Dispatch queue on which the timer handler executes.
    let queue: DispatchQueue
    /// Closure invoked each time the timer fires.
    let handler: () -> Void

    /// Current atomic lifecycle state of the timer.
    @Atomic var state: State = .suspended

    /// Retained timers scheduled via `schedule(interval:immediate:queue:handler:)`.
    static var timers = [QueueTimer]()

    /// Creates and retains a repeating timer scheduled on the given queue.
    static func schedule(interval: TimeInterval, immediate: Bool = false, queue: DispatchQueue = .main, handler: @escaping () -> Void) {
        let timer = QueueTimer(interval: interval, queue: queue, handler: handler)
        Self.timers.append(timer)
    }

    /// Initializes and starts a repeating timer on the specified dispatch queue.
    init(interval: TimeInterval, immediate: Bool = false, queue: DispatchQueue = .main, handler: @escaping () -> Void) {
        self.interval = interval
        self.queue = queue
        self.handler = handler

        self.timer = DispatchSource.makeTimerSource(flags: [], queue: queue)
        if immediate {
            self.timer.schedule(deadline: .now(), repeating: self.interval)
        } else {
            self.timer.schedule(deadline: .now() + self.interval, repeating: self.interval)
        }
        self.timer.setEventHandler { [weak self] in
            self?.handler()
        }
        self.resume()
    }

    deinit {
        timer.setEventHandler {
            // do nothing ...
        }
        // if timer is suspended, we must resume if we're going to cancel.
        timer.cancel()
        resume()
    }

    /// Suspends the timer if it is currently running.
    func suspend() {
        if self.state == .suspended {
            return
        }
        _state.set(.suspended)
        self.timer.suspend()
    }

    /// Resumes the timer if it is currently suspended.
    func resume() {
        if self.state == .resumed {
            return
        }
        _state.set(.resumed)
        self.timer.resume()
    }
}

extension TimeInterval {
    /// Converts an integer count of milliseconds to a `TimeInterval` in seconds.
    static func milliseconds(_ value: Int) -> TimeInterval {
        TimeInterval(value) / 1000
    }

    /// Converts an integer count of seconds to a `TimeInterval`.
    static func seconds(_ value: Int) -> TimeInterval {
        TimeInterval(value)
    }

    /// Converts an integer count of hours to a `TimeInterval` in seconds.
    static func hours(_ value: Int) -> TimeInterval {
        TimeInterval(60 * 60 * value)
    }

    /// Converts an integer count of days to a `TimeInterval` in seconds.
    static func days(_ value: Int) -> TimeInterval {
        TimeInterval((60 * 60 * value) * 24)
    }
}
