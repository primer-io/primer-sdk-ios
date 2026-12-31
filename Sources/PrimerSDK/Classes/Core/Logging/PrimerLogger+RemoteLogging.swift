//
//  PrimerLogger+RemoteLogging.swift
//
//  Copyright © 2027 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

public extension PrimerLogger {
    func error(
        message: String,
        error: Error,
        userInfo: [String: Any]? = nil,
        file: String = #file,
        line: Int = #line,
        function: String = #function
    ) {
        self.error(message: message, userInfo: nil, file: file, line: line, function: function)

        if #available(iOS 15.0, *) {
            sendRemoteError(error, message: message, userInfo: userInfo)
        }
    }

    @available(iOS 15.0, *)
    func info(
        message: String,
        event: String,
        userInfo: [String: Any]? = nil
    ) {
        info(message: message, event: event, userInfo: userInfo, paymentId: nil)
    }
}

extension PrimerLogger {
    /// `paymentId` is sent as `primer.payment_id`.
    @available(iOS 15.0, *)
    func info(
        message: String,
        event: String,
        userInfo: [String: Any]?,
        paymentId: String?
    ) {
        let userInfo = RemoteLogContext.shared.numbered(userInfo)
        let snapshot = LogSessionSnapshot.current(paymentId: paymentId)
        let service = LoggingService.shared
        Task { [message, event, userInfo] in
            await service.logInfo(message: message, event: event, userInfo: userInfo, snapshot: snapshot)
        }
    }

    @available(iOS 15.0, *)
    func warn(
        message: String,
        event: String,
        userInfo: [String: Any]? = nil,
        paymentId: String? = nil
    ) {
        let userInfo = RemoteLogContext.shared.numbered(userInfo)
        let snapshot = LogSessionSnapshot.current(paymentId: paymentId)
        let service = LoggingService.shared
        Task { [message, event, userInfo] in
            await service.logWarning(message: message, event: event, userInfo: userInfo, snapshot: snapshot)
        }
    }

    /// A skipped error takes no log_seq, so only failed sends leave gaps.
    @available(iOS 15.0, *)
    func sendRemoteError(_ error: Error, message: String, userInfo: [String: Any]?, context: RemoteLogContext = .shared) {
        guard error.remoteLogError.shouldReportToDatadog else { return }
        let userInfo = context.numbered(userInfo)
        let snapshot = LogSessionSnapshot.current()
        let service = LoggingService.shared
        Task { [error, userInfo, message] in
            await service.logErrorIfReportable(error, message: message, userInfo: userInfo, snapshot: snapshot)
        }
    }
}
