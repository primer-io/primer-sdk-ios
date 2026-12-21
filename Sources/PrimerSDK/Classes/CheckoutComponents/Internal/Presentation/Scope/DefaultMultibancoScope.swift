//
//  DefaultMultibancoScope.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

/// Pays only when the shopper confirms, as in the Drop-in: a checkout with Multibanco alone opens it through `start()`.
@available(iOS 15.0, *)
@MainActor
final class DefaultMultibancoScope: PrimerPaymentMethodScope, ObservableObject, LogReporter {

    let paymentMethodType = PrimerPaymentMethodType.adyenMultibanco.rawValue

    private(set) var presentationContext: PresentationContext

    var dismissalMechanism: [DismissalMechanism] {
        checkoutScope?.dismissalMechanism ?? []
    }

    var state: AsyncStream<PrimerMultibancoState> {
        AsyncStream { continuation in
            let task = Task { @MainActor in
                for await _ in $internalState.values {
                    continuation.yield(internalState)
                }
                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private weak var checkoutScope: DefaultCheckoutScope?
    private let repository: MultibancoRepository
    private let analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol?

    @Published private var internalState = PrimerMultibancoState()

    private var paymentTask: Task<Void, Never>?

    init(
        checkoutScope: DefaultCheckoutScope,
        presentationContext: PresentationContext = .fromPaymentSelection,
        repository: MultibancoRepository,
        analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol? = nil
    ) {
        self.checkoutScope = checkoutScope
        self.presentationContext = presentationContext
        self.repository = repository
        self.analyticsInteractor = analyticsInteractor
    }

    func start() {
        guard paymentTask == nil else { return }
        internalState.status = .ready
    }

    func submit() {
        guard paymentTask == nil else { return }
        paymentTask = Task { [self] in
            await performPayment()
            paymentTask = nil
        }
    }

    func cancel() {
        internalState.status = .ready
        checkoutScope?.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
    }

    func onBack() {
        guard presentationContext.shouldShowBackButton else { return }
        // Back is on screen only until the payment starts, so a running attempt can still be stopped.
        paymentTask?.cancel()
        checkoutScope?.checkoutNavigator.navigateBack()
    }

    private func performPayment() async {
        guard let checkoutScope else { return }

        internalState.status = .submitting

        do {
            do {
                // Before `startProcessing()`, as UIKit drops merchant UI raised during its transition.
                try await checkoutScope.invokeBeforePaymentCreate(paymentMethodType: paymentMethodType)
                try Task.checkCancellation()
            } catch {
                // Stopped before the payment started: the confirm step comes back and no outcome is reported.
                guard error is CancellationError || Task.isCancelled else { throw error }
                internalState.status = .ready
                return
            }

            checkoutScope.startProcessing(payingWith: self)

            await analyticsInteractor?.trackProcessingStarted(paymentMethodType)
            await analyticsInteractor?.trackSubmitted(paymentMethodType)

            let result: PaymentResult = switch try await repository.pay() {
            case let .requiresAction(voucher): voucher
            case let .completed(created): created
            }

            internalState.status = .success
            checkoutScope.handlePaymentSuccess(result)
        } catch {
            let failure = PaymentFailure(unwrapping: error)
            if case .cancelled = failure.error {
                logger.debug(message: "Multibanco payment cancelled by user")
                internalState.status = .ready
                checkoutScope.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
                return
            }

            // A merchant abort comes before `startProcessing()`, and Retry needs the attempt it records.
            checkoutScope.startProcessing(payingWith: self)
            internalState.status = .failure(failure.error.localizedDescription)
            checkoutScope.handlePaymentError(failure.error, checkoutData: failure.checkoutData)
        }
    }
}
