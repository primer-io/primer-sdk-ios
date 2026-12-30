//
//  BackendDrivenCheckoutEndpoint.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) import PrimerNetworking

/// Read once when a run starts, so a run that outlives its checkout never uses the session of the next one.
struct BackendDrivenSession {
    let configuration = PrimerAPIConfiguration.current
    let headers = PrimerRuntimeHeaders.default

    var hosts: [String] { [configuration?.pciUrl, configuration?.coreUrl].compactMap { $0 } }
    var clientSessionId: String { configuration?.clientSession?.clientSessionId ?? "unknown" }
}

enum BackendDrivenCheckoutEndpoint {
    case manifest(environment: PrimerEnvironment)
    case pay(paymentMethod: PrimerPaymentMethod, idempotencyKey: String, session: BackendDrivenSession = .init())
    case payWithToken(paymentInstrumentTokenId: String, idempotencyKey: String, session: BackendDrivenSession = .init())
    case setup(paymentMethod: PrimerPaymentMethod, idempotencyKey: String, session: BackendDrivenSession = .init())
    case pollSetup(setupId: String, fingerprint: String?, session: BackendDrivenSession = .init())
    case expandClientSession(session: BackendDrivenSession = .init())
}

extension BackendDrivenCheckoutEndpoint: Endpoint {
    private var session: BackendDrivenSession? {
        switch self {
        case let .pay(_, _, session), let .payWithToken(_, _, session), let .setup(_, _, session),
             let .pollSetup(_, _, session), let .expandClientSession(session): session
        case .manifest: nil
        }
    }

    var baseURL: String? {
        switch self {
        case .expandClientSession, .pay, .payWithToken, .setup, .pollSetup: session?.configuration?.pciUrl
        case .manifest: "https://sdk.primer.io/"
        }
    }

    var path: String {
        switch self {
        case let .manifest(environment):"state-processor/v0/manifests/\(environment.rawValue.lowercased()).json"
        case let .pay(_, _, session), let .payWithToken(_, _, session): "client-session/\(session.clientSessionId):pay"
        case .setup: "/payment-method-setups"
        case let .pollSetup(setupId, _, _): "/payment-method-setups/\(setupId)"
        case let .expandClientSession(session): "client-session/\(session.clientSessionId)"
        }
    }

    var method: HTTPMethod {
        switch self {
        case .pay, .payWithToken, .setup: .post
        case .expandClientSession, .manifest, .pollSetup: .get
        }
    }
    
    var headers: [String : String]? {
        switch self {
        case let .setup(_, idempotencyKey, session), let .pay(_, idempotencyKey, session), let .payWithToken(_, idempotencyKey, session):
            session.headers.merging(["X-Idempotency-Key": idempotencyKey]) { $1 }
        case .pollSetup, .expandClientSession: session?.headers
        case .manifest: PrimerRuntimeHeaders.default
        }
    }
    
    var queryParameters: [String : String]? {
        switch self {
        case .manifest, .pay, .payWithToken, .setup: nil
        case let .pollSetup(_, fingerprint, _): fingerprint.map { ["fingerprint": $0] }
        case .expandClientSession: ["expand" : "clientInstruction"]
        }
    }
    
    var body: Data? {
        switch self {
        case .manifest, .expandClientSession, .pollSetup: return nil
        case let .payWithToken(paymentInstrumentTokenId, _, _):
            return try? TokenPayBody(paymentInstrumentTokenId: paymentInstrumentTokenId).data()
        case let .setup(paymentMethod: method, _, _):
            return try? SetupBody(paymentMethodConfigId: method.id).data()
        case .pay:
            guard let paymentMethod, let options = paymentMethod.merchantOptions else { return nil }
            let body = PayBody(
                paymentMethodConfigId: paymentMethod.id,
                processorMerchantAccountId: options.merchantAccountId,
                paymentMethodType: paymentMethod.type
            )
            return try? body.data()
        }
    }
    
    var paymentMethod: PrimerPaymentMethod? {
        switch self {
        case .manifest, .expandClientSession, .pollSetup, .payWithToken: nil
        case let .pay(paymentMethod, _, session), let .setup(paymentMethod, _, session):
            session.configuration?.paymentMethods?.first(where: { $0.type == paymentMethod.type })
        }
    }
        
    var timeout: TimeInterval? { 30 }
    
}

private extension PrimerPaymentMethod {
    var merchantOptions: MerchantOptions? { options as? MerchantOptions }
}
