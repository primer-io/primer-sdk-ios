//
//  DefaultRetailOutletsScope.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
@MainActor
final class DefaultRetailOutletsScope: PrimerRetailOutletsScope, ObservableObject, LogReporter {

    let paymentMethodType: String

    private(set) var presentationContext: PresentationContext

    var dismissalMechanism: [DismissalMechanism] {
        checkoutScope?.dismissalMechanism ?? []
    }

    var state: AsyncStream<PrimerRetailOutletsState> {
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
    private let repository: RetailOutletsRepository
    private let analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol?

    @Published private var internalState = PrimerRetailOutletsState()

    private var paymentTask: Task<Void, Never>?
    private var hasStarted = false

    init(
        paymentMethodType: String = PrimerPaymentMethodType.xenditRetailOutlets.rawValue,
        checkoutScope: DefaultCheckoutScope,
        presentationContext: PresentationContext = .fromPaymentSelection,
        repository: RetailOutletsRepository,
        analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol? = nil
    ) {
        self.paymentMethodType = paymentMethodType
        self.checkoutScope = checkoutScope
        self.presentationContext = presentationContext
        self.repository = repository
        self.analyticsInteractor = analyticsInteractor
    }

    func start() {
        guard !hasStarted, paymentTask == nil else { return }
        hasStarted = true
        paymentTask = Task { [self] in
            await loadOutlets()
            paymentTask = nil
        }
    }

    func prepareForReentry() {
        hasStarted = false
    }

    func selectOutlet(_ outlet: RetailOutlet) {
        guard !outlet.isDisabled, paymentTask == nil else { return }
        internalState.selectedOutlet = outlet
        paymentTask = Task { [self] in
            await analyticsInteractor?.trackDetailsEntered(paymentMethodType)
            await performPayment()
            paymentTask = nil
        }
    }

    func submit() {
        guard internalState.selectedOutlet != nil, paymentTask == nil else { return }
        paymentTask = Task { [self] in
            await performPayment()
            paymentTask = nil
        }
    }

    func cancel() {
        internalState.status = .idle
        checkoutScope?.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
    }

    func onBack() {
        if presentationContext.shouldShowBackButton {
            checkoutScope?.checkoutNavigator.navigateBack()
        }
    }

    private func loadOutlets() async {
        internalState = PrimerRetailOutletsState(status: .loading)

        do {
            let outlets = try await repository.fetchOutlets()
            guard !outlets.isEmpty else {
                throw PrimerError.invalidValue(key: "retailOutlets", reason: "No retail outlets available")
            }
            internalState.outlets = outlets
            internalState.status = .outletSelection
        } catch {
            // A late failure must not cover what the shopper moved on to, such as a running payment.
            guard checkoutScope?.navigationState == .paymentMethod(paymentMethodType) else {
                hasStarted = false
                return
            }
            let primerError = error as? PrimerError ?? .unknown(message: error.localizedDescription)
            internalState.status = .failure(primerError.localizedDescription)
            checkoutScope?.handlePaymentError(primerError)
        }
    }

    private func performPayment() async {
        guard let checkoutScope, let outlet = internalState.selectedOutlet else { return }

        internalState.status = .submitting

        do {
            do {
                // Before `startProcessing()`, as UIKit drops merchant UI raised during its transition.
                try await checkoutScope.invokeBeforePaymentCreate(paymentMethodType: paymentMethodType)
                try Task.checkCancellation()
            } catch is CancellationError {
                // Stopped before the payment started: the outlets come back and no outcome is reported.
                internalState.status = .outletSelection
                return
            }

            checkoutScope.startProcessing(payingWith: self)

            await analyticsInteractor?.trackProcessingStarted(paymentMethodType)
            await analyticsInteractor?.trackSubmitted(paymentMethodType)

            let result = try await repository.pay(outletId: outlet.id)

            internalState.status = .success
            checkoutScope.handlePaymentSuccess(result)
        } catch {
            let failure = PaymentFailure(unwrapping: error)
            if case .cancelled = failure.error {
                logger.debug(message: "performPayment cancelled by user")
                checkoutScope.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
                return
            }

            checkoutScope.startProcessing(payingWith: self)
            internalState.status = .failure(failure.error.localizedDescription)
            checkoutScope.handlePaymentError(failure.error, checkoutData: failure.checkoutData)
        }
    }
}
