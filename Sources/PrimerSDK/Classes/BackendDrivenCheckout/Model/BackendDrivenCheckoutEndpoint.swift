//
//  BackendDrivenCheckoutEndpoint.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

import Foundation
@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
@_spi(PrimerInternal) import PrimerNetworking

enum BackendDrivenCheckoutEndpoint {
    case manifest(environment: PrimerEnvironment)
    case pay(paymentMethod: PrimerPaymentMethod, idempotencyKey: String)
    case payWithToken(paymentInstrumentTokenId: String, idempotencyKey: String)
    case setup(paymentMethod: PrimerPaymentMethod, idempotencyKey: String)
    case pollSetup(setupId: String, fingerprint: String?)
    case expandClientSession
    case payment(id: String)
}

extension BackendDrivenCheckoutEndpoint: Endpoint {
    var baseURL: String? {
        switch self {
        case .expandClientSession, .pay, .payWithToken, .setup, .pollSetup, .payment: PrimerAPIConfiguration.current?.pciUrl
        case .manifest: "https://sdk.primer.io/"
        }
    }
    
    var path: String {
        switch self {
        case let .manifest(environment):"state-processor/v0/manifests/\(environment.rawValue.lowercased()).json"
        case .pay, .payWithToken: "client-session/\(PrimerAPIConfigurationModule.clientSessionId):pay"
        case .setup: "/payment-method-setups"
        case let .pollSetup(setupId, _): "/payment-method-setups/\(setupId)"
        case .expandClientSession: "client-session/\(PrimerAPIConfigurationModule.clientSessionId)"
        case let .payment(id): "payments/\(id)"
        }
    }
    
    var method: HTTPMethod {
        switch self {
        case .pay, .payWithToken, .setup: .post
        case .expandClientSession, .manifest, .pollSetup, .payment: .get
        }
    }
    
    var headers: [String : String]? {
        switch self {
        case let .setup(_, idempotencyKey), let .pay(_, idempotencyKey), let .payWithToken(_, idempotencyKey):
            PrimerRuntimeHeaders.idempotent(key: idempotencyKey)
        case .manifest, .pollSetup, .expandClientSession: PrimerRuntimeHeaders.default
        case .payment: PrimerRuntimeHeaders.default.merging(["X-Api-Version": PrimerApiVersion.V2_4.rawValue]) { $1 }
        }
    }
    
    var queryParameters: [String : String]? {
        switch self {
        case .manifest, .pay, .payWithToken, .setup: nil
        case let .pollSetup(_, fingerprint): fingerprint.map { ["fingerprint": $0] }
        case .expandClientSession: ["expand" : "clientInstruction"]
        case .payment: ["expand": "requiredAction"]
        }
    }
    
    var body: Data? {
        switch self {
        case .manifest, .expandClientSession, .pollSetup, .payment: return nil
        case let .payWithToken(paymentInstrumentTokenId, _):
            return try? TokenPayBody(paymentInstrumentTokenId: paymentInstrumentTokenId).data()
        case let .setup(paymentMethod: method, _):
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
        case .manifest, .expandClientSession, .pollSetup, .payWithToken, .payment: nil
        case let .pay(paymentMethod, _), let .setup(paymentMethod, _):
            PrimerAPIConfigurationModule.paymentMethods?.first(where: { $0.type == paymentMethod.type })
        }
    }
        
    var timeout: TimeInterval? { 30 }
    
}

private extension PrimerAPIConfigurationModule {
    static var clientSessionId: String { apiConfiguration?.clientSession?.clientSessionId ?? "unknown" }
    static var paymentMethods: [PrimerPaymentMethod]? { apiConfiguration?.paymentMethods }
}

private extension PrimerPaymentMethod {
    var merchantOptions: MerchantOptions? { options as? MerchantOptions }
}
