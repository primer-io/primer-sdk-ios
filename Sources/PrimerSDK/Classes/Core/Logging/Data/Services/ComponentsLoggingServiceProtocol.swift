//
//  ComponentsLoggingServiceProtocol.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

@available(iOS 15.0, *)
protocol ComponentsLoggingServiceProtocol: Actor {
    func logErrorIfReportable(_ error: Error, message: String?, userInfo: [String: Any]?, snapshot: LogSessionSnapshot) async
    func logInfo(message: String, event: String, userInfo: [String: Any]?, snapshot: LogSessionSnapshot) async
    func logWarning(message: String, event: String, userInfo: [String: Any]?, snapshot: LogSessionSnapshot) async
    func logError(
        message: String,
        event: String?,
        errorMessage: String?,
        stack: String?,
        userInfo: [String: Any]?,
        snapshot: LogSessionSnapshot
    ) async
}

@available(iOS 15.0, *)
extension ComponentsLoggingServiceProtocol {
    /// For callers that log where the event happens, so the snapshot taken here is the call-time one.
    nonisolated func logInfo(message: String, event: String, userInfo: [String: Any]?) async {
        await logInfo(message: message, event: event, userInfo: userInfo, snapshot: .current())
    }

    nonisolated func logWarning(message: String, event: String, userInfo: [String: Any]?) async {
        await logWarning(message: message, event: event, userInfo: userInfo, snapshot: .current())
    }

    nonisolated func logError(message: String, event: String?, errorMessage: String?, stack: String?, userInfo: [String: Any]?) async {
        await logError(message: message, event: event, errorMessage: errorMessage, stack: stack, userInfo: userInfo, snapshot: .current())
    }
}
