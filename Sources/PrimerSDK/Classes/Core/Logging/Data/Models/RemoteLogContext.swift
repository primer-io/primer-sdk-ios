//
//  RemoteLogContext.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation

/// Fields merged into every remote log until cleared, like the Web SDK's log context.
/// Read when the log call is made, not when it is sent, so a clear right after a log can't race it.
final class RemoteLogContext: @unchecked Sendable {
  static let shared = RemoteLogContext()

  private var fields: [String: Any] = [:]
  private var sessionId: String?
  private var seq = 0
  private let lock = NSLock()

  subscript(key: String) -> Any? {
    get { lock.withLock { fields[key] } }
    set { lock.withLock { fields[key] = newValue } }
  }

  /// Kept apart from `PrimerInternal`'s id, which core `dismiss()` clears mid-checkout. A new id restarts log_seq.
  var checkoutSessionId: String? {
    get { lock.withLock { sessionId } }
    set {
      lock.withLock {
        if newValue != sessionId { seq = 0 }
        sessionId = newValue
      }
    }
  }

  /// The caller's fields win over the context.
  func merged(into userInfo: [String: Any]?) -> [String: Any]? {
    let context = lock.withLock { fields }
    guard !context.isEmpty else { return userInfo }
    return context.merging(userInfo ?? [:]) { _, caller in caller }
  }

  /// Taken when a log is called, since each log is sent from its own Task.
  func nextSeq() -> Int {
    lock.withLock {
      seq += 1
      return seq
    }
  }

  /// `merged(into:)` plus the next log_seq, which replaces any caller value.
  func numbered(_ userInfo: [String: Any]?) -> [String: Any] {
    var userInfo = merged(into: userInfo) ?? [:]
    userInfo[LogMessageObject.logSeqKey] = nextSeq()
    return userInfo
  }
}
