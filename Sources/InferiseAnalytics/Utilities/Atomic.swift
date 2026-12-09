//
//  Atomic.swift
//  InferiseAnalytics
//
//  Created by Brandon Sneed on 4/8/21.
//

import Foundation

/*
 Revised the implementation yet again.  Tiziano Coriano noticed that this wrapper
 can be misleading about it's atomicity.  A single set would be atomic, but a compound
 operation like += would cause an atomic read, and a separate atomic write, in which
 point another thread could've changed the value we're now working off of.

 This implementation removes the ability to set wrappedValue, and callers now must use
 the set() or mutate() functions explicitly to ensure a proper atomic mutation.

 The use of a dispatch queue was also removed in favor of an unfair lock (yes, it's
 implemented correctly).
 */

/// Thread-safe property wrapper protecting reads and explicit atomic mutations with a lock.
@propertyWrapper
public class Atomic<T> {
    #if os(Linux) || os(Windows)
        /// Platform fallback lock used on non-Apple operating systems.
        let swiftLock: NSLock
    #else
        /// Pointer alias for the underlying Apple unfair lock storage.
        typealias os_unfair_lock_t = UnsafeMutablePointer<os_unfair_lock_s> // swiftlint:disable:this type_name
        /// Heap-allocated unfair lock synchronizing access to `value`.
        var unfairLock: os_unfair_lock_t
    #endif

    /// Underlying value guarded by the lock.
    var value: T

    /// Creates a new atomic wrapper initialized with the given value.
    /// - Parameter value: Initial value to store.
    public init(wrappedValue value: T) {
        #if os(Linux) || os(Windows)
            self.swiftLock = NSLock()
        #else
            self.unfairLock = UnsafeMutablePointer<os_unfair_lock_s>.allocate(capacity: 1)
            self.unfairLock.initialize(to: os_unfair_lock())
        #endif
        self.value = value
    }

    deinit {
        #if !os(Linux) && !os(Windows)
            unfairLock.deallocate()
        #endif
    }

    /// Returns a thread-safe snapshot of the wrapped value.
    public var wrappedValue: T {
        lock()
        defer { unlock() }
        return self.value
    }

    /// Atomically replaces the wrapped value.
    /// - Parameter newValue: New value to assign.
    public func set(_ newValue: T) {
        self.mutate { $0 = newValue }
    }

    /// Atomically mutates the wrapped value inside a critical section.
    /// - Parameter mutation: Closure invoked with exclusive `inout` access to the stored value.
    public func mutate(_ mutation: (inout T) -> Void) {
        lock()
        defer { unlock() }
        mutation(&self.value)
    }
}

extension Atomic {
    /// Acquires the underlying platform lock.
    func lock() {
        #if os(Linux) || os(Windows)
            self.swiftLock.lock()
        #else
            os_unfair_lock_lock(self.unfairLock)
        #endif
    }

    /// Releases the underlying platform lock.
    func unlock() {
        #if os(Linux) || os(Windows)
            self.swiftLock.unlock()
        #else
            os_unfair_lock_unlock(self.unfairLock)
        #endif
    }
}
