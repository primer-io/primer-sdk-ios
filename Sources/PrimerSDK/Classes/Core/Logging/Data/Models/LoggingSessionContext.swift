//
//  LoggingSessionContext.swift
//
//  Copyright © 2027 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation

// MARK: - Integration Type

public enum CheckoutComponentsIntegrationType: String, Sendable {
    case swiftUI = "swift_ui"
    case uiKit = "ui_kit"
    case reactNative = "react_native"
}

// MARK: - Logging Session Context

public actor LoggingSessionContext {
    // MARK: - Constants

    private enum Constants {
        static let unknownIosApp = "unknown-ios-app"
        static let unknownValue = "unknown"
    }

    // MARK: - Singleton

    public static let shared = LoggingSessionContext()

    // MARK: - Session Properties

    private var environment: AnalyticsEnvironment
    private var sdkVersion: String
    private var clientSessionToken: String?
    private var sdkInitStartTime: CFAbsoluteTime?
    private var hostname: String
    private var integrationType: CheckoutComponentsIntegrationType?

    // MARK: - Initialization

    private init() {
        environment = .production
        sdkVersion = ""
        clientSessionToken = nil
        sdkInitStartTime = nil
        hostname = Bundle.main.bundleIdentifier ?? Constants.unknownIosApp
        integrationType = nil
    }

    // MARK: - Public Methods

    public func initialize(clientToken: String, integrationType: CheckoutComponentsIntegrationType) {
        clientSessionToken = clientToken
        self.integrationType = integrationType

        // Parse JWT client token to extract environment
        let components = clientToken.components(separatedBy: ".")
        guard components.count == 3,
              let payloadData = Data(base64Encoded: components[1].base64PaddedString())
        else {
            // Invalid token format - use defaults
            environment = .production
            sdkVersion = VersionUtils.releaseVersionNumber ?? Constants.unknownValue
            return
        }

        do {
            let json = try JSONSerialization.jsonObject(with: payloadData) as? [String: Any]

            // Parse environment - check both "env" and "environment" for compatibility
            if let envString = json?["env"] as? String {
                environment = AnalyticsEnvironment(rawValue: envString) ?? .production
            } else if let envString = json?["environment"] as? String {
                environment = AnalyticsEnvironment(rawValue: envString) ?? .production
            } else {
                environment = .production
            }

            sdkVersion = VersionUtils.releaseVersionNumber ?? Constants.unknownValue
        } catch {
            // JSON parsing failed - use defaults
            environment = .production
            sdkVersion = VersionUtils.releaseVersionNumber ?? Constants.unknownValue
        }
    }

    public func initialize(
        environment: AnalyticsEnvironment,
        sdkVersion: String,
        clientSessionToken: String?,
        integrationType: CheckoutComponentsIntegrationType? = nil
    ) {
        self.environment = environment
        self.sdkVersion = sdkVersion
        self.clientSessionToken = clientSessionToken
        self.integrationType = integrationType
    }

    public func recordInitStartTime() {
        sdkInitStartTime = CFAbsoluteTimeGetCurrent()
    }

    public func calculateInitDuration() -> Int? {
        guard let startTime = sdkInitStartTime else { return nil }
        let currentTime = CFAbsoluteTimeGetCurrent()
        return Int((currentTime - startTime) * 1000)
    }

    /// Reads SDK state now, off the actor; logs use the snapshot taken when they were called.
    public nonisolated func getSessionData() async -> SessionData {
        await getSessionData(.current())
    }

    func getSessionData(_ snapshot: LogSessionSnapshot) -> SessionData {
        SessionData(
            environment: environment,
            checkoutSessionId: snapshot.checkoutSessionId ?? "",
            clientSessionId: snapshot.clientSessionId ?? "",
            primerAccountId: parsePrimerAccountId(configAccountId: snapshot.primerAccountId) ?? "",
            sdkVersion: sdkVersion,
            clientSessionToken: clientSessionToken,
            hostname: hostname,
            integrationType: integrationType,
            customerId: snapshot.customerId,
            paymentIntent: snapshot.paymentIntent,
            availablePaymentMethods: snapshot.availablePaymentMethods,
            paymentId: snapshot.paymentId
        )
    }

    // MARK: - Internal Methods (for testing)

    func resetInitStartTime() {
        sdkInitStartTime = nil
    }

    // MARK: - Private Helpers

    private func parsePrimerAccountId(configAccountId: String?) -> String? {
        if let configAccountId, !configAccountId.isEmpty {
            return configAccountId
        }

        // Fallback to parsing from JWT token
        guard let token = clientSessionToken else { return nil }

        let components = token.components(separatedBy: ".")
        guard components.count == 3,
              let payloadData = Data(base64Encoded: components[1].base64PaddedString()),
              let json = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any]
        else {
            return nil
        }

        // Try both "primerAccountId" and "accountId" keys
        if let accountId = json["primerAccountId"] as? String, !accountId.isEmpty {
            return accountId
        }
        if let accountId = json["accountId"] as? String, !accountId.isEmpty {
            return accountId
        }

        return nil
    }

    // MARK: - Nested Types

    public struct SessionData: Sendable {
        public let environment: AnalyticsEnvironment
        public let checkoutSessionId: String
        public let clientSessionId: String
        public let primerAccountId: String
        public let sdkVersion: String
        public let clientSessionToken: String?
        public let hostname: String
        public let integrationType: CheckoutComponentsIntegrationType?
        let customerId: String?
        let paymentIntent: String?
        let availablePaymentMethods: [String]
        var paymentId: String?
    }
}

// MARK: - Log Session Snapshot

/// SDK state read when a log is called, so a log sent later never carries the next checkout's ids.
struct LogSessionSnapshot: Sendable {
    var checkoutSessionId: String?
    var clientSessionId: String?
    var primerAccountId: String?
    var customerId: String?
    var paymentIntent: String?
    var availablePaymentMethods: [String] = []
    /// The payment the log is about, sent as `primer.payment_id`.
    var paymentId: String?

    static func current(paymentId: String? = nil) -> Self {
        let configuration = PrimerAPIConfigurationModule.apiConfiguration
        return Self(
            checkoutSessionId: RemoteLogContext.shared.checkoutSessionId ?? PrimerInternal.shared.checkoutSessionId,
            clientSessionId: configuration?.clientSession?.clientSessionId,
            primerAccountId: configuration?.primerAccountId,
            customerId: configuration?.clientSession?.customer?.id,
            paymentIntent: PrimerInternal.shared.intent?.rawValue.lowercased(),
            availablePaymentMethods: configuration?.paymentMethods?.compactMap { $0.internalPaymentMethodType?.rawValue } ?? [],
            paymentId: paymentId
        )
    }
}

// MARK: - String Extension for Base64 Padding

extension String {
    fileprivate func base64PaddedString() -> String {
        var base64 = replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")

        let paddingLength = (4 - base64.count % 4) % 4
        base64 += String(repeating: "=", count: paddingLength)
        return base64
    }
}
