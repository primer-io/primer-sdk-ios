//
//  CancellableOneShot.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation

/// Lets a cancellation resume a waiting `OneShotContinuation` before its owner answers.
/// Holds it weakly, so an owner that drops it unanswered ends the wait too, through its `deinit`.
@available(iOS 15.0, *)
final class CancellableOneShot<T>: @unchecked Sendable {
  private weak var oneShot: OneShotContinuation<T>?
  private var isCancelled = false
  private let lock = NSLock()

  /// Returns `nil`, resuming with `CancellationError`, when the wait was cancelled before it started.
  func attach(_ continuation: CheckedContinuation<T, Error>) -> OneShotContinuation<T>? {
    lock.lock()
    defer { lock.unlock() }
    guard !isCancelled else {
      continuation.resume(throwing: CancellationError())
      return nil
    }
    let oneShot = OneShotContinuation(continuation)
    self.oneShot = oneShot
    return oneShot
  }

  /// True also when the cancel came after an answer, which the waiter has not seen yet.
  var wasCancelled: Bool {
    lock.lock()
    defer { lock.unlock() }
    return isCancelled
  }

  func cancel() {
    lock.lock()
    isCancelled = true
    let oneShot = oneShot
    lock.unlock()
    oneShot?.resume(throwing: CancellationError())
  }
}
