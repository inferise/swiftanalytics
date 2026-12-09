//
//  CompletionGroup.swift
//
//
//  Created by Brandon Sneed on 4/17/24.
//

import Foundation

/// Coordinates a batch of `DispatchGroup`-tracked work items and invokes a single completion callback.
class CompletionGroup {
    /// Queue used to dispatch group execution and completion notification.
    let queue: DispatchQueue
    /// Registered work items scheduled to run when `run(mode:completion:)` is called.
    var items = [(DispatchGroup) -> Void]()

    /// Creates a completion group executing on the specified dispatch queue.
    init(queue: DispatchQueue) {
        self.queue = queue
    }

    /// Appends a work item that will receive the shared `DispatchGroup`.
    func add(workItem: @escaping (DispatchGroup) -> Void) {
        self.items.append(workItem)
    }

    /// Runs all registered work items either synchronously or asynchronously and invokes `completion` once all finish.
    func run(mode: OperatingMode, completion: @escaping () -> Void) {
        // capture self strongly on purpose
        let task: () -> Void = { [self] in
            let group = DispatchGroup()
            group.enter()
            group.notify(queue: self.queue) { [weak self] in
                completion()
                self?.items.removeAll()
            }

            for item in self.items {
                item(group)
            }

            group.leave()

            if mode == .synchronous {
                group.wait()
            }
        }

        switch mode {
        case .synchronous:
            self.queue.sync {
                task()
            }
        case .asynchronous:
            self.queue.async {
                task()
            }
        }
    }
}
