//
//  Debouncer.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation

@_spi(PrimerInternal)
public final class Debouncer {
    private var workItem: DispatchWorkItem?
    // Callers debounce from several threads, so cancel-and-replace must be one step.
    private let lock = NSLock()
    private let queue: DispatchQueue
    private let delay: TimeInterval

    public init(delay: TimeInterval, queue: DispatchQueue = DispatchQueue.main) {
        self.delay = delay
        self.queue = queue
    }

    public func debounce(_ action: @escaping () -> Void) {
        let newWorkItem = DispatchWorkItem(block: action)
        lock.withLock {
            workItem?.cancel()
            workItem = newWorkItem
        }
        queue.asyncAfter(deadline: .now() + delay, execute: newWorkItem)
    }

    public func cancel() {
        lock.withLock { workItem?.cancel() }
    }
}
