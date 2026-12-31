//
//  IPay88SDKPresenter.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

#if canImport(PrimerIPay88MYSDK)
    import PrimerIPay88MYSDK
#endif

@available(iOS 15.0, *)
extension IPay88PaymentMethod {
    /// `nil` when the app does not link PrimerIPay88MYSDK.
    @MainActor
    static func makePresenter() -> IPay88Presenting? {
        #if canImport(PrimerIPay88MYSDK)
            IPay88SDKPresenter()
        #else
            nil
        #endif
    }
}

#if canImport(PrimerIPay88MYSDK)
    @available(iOS 15.0, *)
    @MainActor
    final class IPay88SDKPresenter: IPay88Presenting {

        private let window = ThirdPartyWindow()
        private var onResult: (@MainActor (IPay88PageResult) -> Void)?

        func present(_ request: IPay88PaymentRequest, onResult: @escaping @MainActor (IPay88PageResult) -> Void) {
            self.onResult = onResult
            let payment = PrimerIPay88Payment(
                merchantCode: request.merchantCode,
                paymentId: request.paymentId,
                refNo: request.refNo,
                amount: request.amount,
                currency: request.currency,
                prodDesc: request.prodDesc,
                userName: request.userName,
                userEmail: request.userEmail,
                userContact: request.userContact,
                remark: request.remark,
                lang: request.lang,
                country: request.country,
                backendPostURL: request.backendPostURL,
                appdeeplink: nil,
                actionType: request.actionType,
                tokenId: nil,
                promoCode: nil,
                fixPaymentId: request.paymentId,
                transId: nil,
                authCode: nil
            )
            window.show(PrimerIPay88ViewController(delegate: self, payment: payment))
        }

        func dismiss() {
            onResult = nil
            window.hide()
        }
    }

    @available(iOS 15.0, *)
    extension IPay88SDKPresenter: @preconcurrency PrimerIPay88ViewControllerDelegate {
        func primerIPay88ViewDidLoad() {
            // `present` already shows the window, so a loaded page changes nothing.
        }

        func primerIPay88PaymentSessionCompleted(payment: PrimerIPay88Payment?, error: PrimerIPay88Error?) {
            guard case let .iPay88Error(description, _)? = error else {
                onResult?(.completed)
                return
            }
            let reference = "transId: \(payment?.transId ?? "nil"), refNo: \(payment?.refNo ?? "nil")"
            onResult?(.failed("iPay88 payment (\(reference)) failed with error '\(description)'"))
        }

        func primerIPay88PaymentCancelled(payment _: PrimerIPay88Payment?, error _: PrimerIPay88Error?) {
            onResult?(.cancelled)
        }
    }
#endif
