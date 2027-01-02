//
//  LoggingService.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

@available(iOS 15.0, *)
actor LoggingService: LogReporter, ComponentsLoggingServiceProtocol {
  /// Settable so tests can swap in a no-op and never post to the production logs host.
  static var shared: any ComponentsLoggingServiceProtocol {
    get { lock.withLock { current } }
    set { lock.withLock { current = newValue } }
  }

  private static let lock = NSLock()
  private nonisolated(unsafe) static var current: any ComponentsLoggingServiceProtocol =
    LoggingService(networkClient: LogNetworkClient(), payloadBuilder: LogPayloadBuilder())

  private let networkClient: any LogNetworkClientProtocol
  private let payloadBuilder: any LogPayloadBuilding
  private let logContext: RemoteLogContext

  init(
    networkClient: any LogNetworkClientProtocol,
    payloadBuilder: any LogPayloadBuilding,
    logContext: RemoteLogContext = .shared
  ) {
    self.networkClient = networkClient
    self.payloadBuilder = payloadBuilder
    self.logContext = logContext
  }

  // MARK: - Public Methods

  func logErrorIfReportable(
    _ error: Error,
    message: String? = nil,
    userInfo: [String: Any]? = nil,
    snapshot: LogSessionSnapshot
  ) async {
    let error = error.remoteLogError
    guard error.shouldReportToDatadog else {
      Self.logger.debug(message: "[Logging] Skipping non-reportable error: \(error)")
      return
    }

    await dispatch(label: "ERROR", userInfo: userInfo, snapshot: snapshot) { sessionData, userInfo in
      try payloadBuilder.buildErrorPayload(
        message: message ?? Self.extractDatadogMessage(from: error),
        errorMessage: error.localizedDescription,
        diagnosticsId: Self.extractDiagnosticsId(from: error),
        stack: String(describing: error),
        event: Self.extractErrorId(from: error),
        userInfo: userInfo,
        sessionData: sessionData
      )
    }
  }

  func logInfo(message: String, event: String, userInfo: [String: Any]? = nil, snapshot: LogSessionSnapshot) async {
    await dispatch(label: "INFO", userInfo: userInfo, snapshot: snapshot) { sessionData, userInfo in
      try payloadBuilder.buildInfoPayload(
        message: message,
        event: event,
        userInfo: userInfo,
        sessionData: sessionData
      )
    }
  }

  func logWarning(message: String, event: String, userInfo: [String: Any]? = nil, snapshot: LogSessionSnapshot) async {
    await dispatch(label: "WARN", userInfo: userInfo, snapshot: snapshot) { sessionData, userInfo in
      try payloadBuilder.buildInfoPayload(
        message: message,
        event: event,
        status: .warn,
        userInfo: userInfo,
        sessionData: sessionData
      )
    }
  }

  func logError(
    message: String,
    event: String? = nil,
    errorMessage: String? = nil,
    stack: String? = nil,
    userInfo: [String: Any]? = nil,
    snapshot: LogSessionSnapshot
  ) async {
    await dispatch(label: "ERROR", userInfo: userInfo, snapshot: snapshot) { sessionData, userInfo in
      try payloadBuilder.buildErrorPayload(
        message: message,
        errorMessage: errorMessage,
        diagnosticsId: nil,
        stack: stack,
        event: event,
        userInfo: userInfo,
        sessionData: sessionData
      )
    }
  }

  // MARK: - Private Methods

  private func dispatch(
    label: String,
    userInfo: [String: Any]?,
    snapshot: LogSessionSnapshot,
    makePayload: (LoggingSessionContext.SessionData, [String: Any]) throws -> LogPayload
  ) async {
    var userInfo = userInfo ?? [:]
    // RN bridge logs arrive without a number.
    if userInfo[LogMessageObject.logSeqKey] as? Int == nil {
      userInfo[LogMessageObject.logSeqKey] = logContext.nextSeq()
    }
    do {
      let sessionData = await LoggingSessionContext.shared.getSessionData(snapshot)
      let payload = try makePayload(sessionData, userInfo)
      let endpoint = LogEnvironmentProvider.getEndpointURL(for: sessionData.environment)

      try await networkClient.send(
        payload: payload,
        to: endpoint,
        token: sessionData.clientSessionToken
      )
    } catch {
      Self.logger.error(
        message: "[Logging] Failed to send \(label) log: \(error.localizedDescription)")
    }
  }

  private static func extractDatadogMessage(from error: Error) -> String {
    extractErrorId(from: error)?
      .replacingOccurrences(of: "-", with: " ")
      .capitalized ?? "Unknown error"
  }

  private static func extractErrorId(from error: Error) -> String? {
    (error as? PrimerError)?.errorId ?? (error as? InternalError)?.errorId
  }

  private static func extractDiagnosticsId(from error: Error) -> String? {
    (error as? PrimerError)?.diagnosticsId ?? (error as? InternalError)?.diagnosticsId
  }
}

// MARK: - Error Wrapping

protocol RemoteLogErrorWrapping {
  var wrappedError: Error { get }
}

// MARK: - Error Extension

@available(iOS 15.0, *)
extension Error {
  var shouldReportToDatadog: Bool {
    (self as? PrimerErrorProtocol)?.isReportable ?? true
  }

  var remoteLogError: Error { (self as? RemoteLogErrorWrapping)?.wrappedError ?? self }
}
