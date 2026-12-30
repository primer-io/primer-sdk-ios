//
//  DefaultBankSelectorScope.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
@MainActor
final class DefaultBankSelectorScope: PrimerBankSelectorScope, ObservableObject, LogReporter {

    let paymentMethodType: String

    private(set) var presentationContext: PresentationContext

    var dismissalMechanism: [DismissalMechanism] {
        checkoutScope?.dismissalMechanism ?? []
    }

    var state: AsyncStream<PrimerBankSelectorState> {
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
    private let interactor: ProcessWebRedirectPaymentInteractor
    private let repository: BankSelectorRepository
    private let redirectRepository: PollingCancelling?
    private let analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol?

    @Published private var internalState = PrimerBankSelectorState()

    private var loadTask: Task<Void, Never>?
    private var paymentTask: Task<Void, Never>?
    private var hasStarted = false

    init(
        paymentMethodType: String = PrimerPaymentMethodType.adyenDotPay.rawValue,
        checkoutScope: DefaultCheckoutScope,
        presentationContext: PresentationContext = .fromPaymentSelection,
        interactor: ProcessWebRedirectPaymentInteractor,
        repository: BankSelectorRepository,
        redirectRepository: PollingCancelling? = nil,
        analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol? = nil
    ) {
        self.paymentMethodType = paymentMethodType
        self.checkoutScope = checkoutScope
        self.presentationContext = presentationContext
        self.interactor = interactor
        self.repository = repository
        self.redirectRepository = redirectRepository
        self.analyticsInteractor = analyticsInteractor
    }

    func start() {
        guard !hasStarted, paymentTask == nil else { return }
        hasStarted = true
        // The request itself cannot be stopped, so an older one must neither block this one nor change what it shows.
        loadTask?.cancel()
        loadTask = Task { [self] in await loadBanks() }
    }

    func prepareForReentry() {
        hasStarted = false
    }

    func onSearch(query: String) {
        internalState.searchQuery = query
    }

    func selectBank(_ bank: BankSelectorBank) {
        internalState.selectedBank = bank
        submit()
    }

    func submit() {
        guard internalState.selectedBank != nil, paymentTask == nil else { return }
        paymentTask = Task { [self] in
            await performPayment()
            paymentTask = nil
        }
    }

    func cancel() {
        checkoutDidClose()
        internalState.status = .idle
        checkoutScope?.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
    }

    func checkoutDidClose() {
        // The run stops before its next step; the repository closes the bank page, which a cancelled task cannot.
        loadTask?.cancel()
        paymentTask?.cancel()
        redirectRepository?.cancelPolling(paymentMethodType: paymentMethodType)
    }

    func onBack() {
        if presentationContext.shouldShowBackButton {
            checkoutScope?.checkoutNavigator.navigateBack()
        }
    }

    private func loadBanks() async {
        internalState = PrimerBankSelectorState(status: .loading)

        do {
            let banks = try await repository.fetchBanks(paymentMethodType: paymentMethodType)
            guard !Task.isCancelled else { return }
            internalState.banks = banks
            internalState.status = .bankSelection
        } catch {
            // A swiped modal cancels the task but keeps the navigation.
            guard !Task.isCancelled else { return }
            // The shopper left, so the failure must not cover what runs now, which may be another payment.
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
        guard let checkoutScope, let bank = internalState.selectedBank else { return }

        internalState.status = .submitting

        do {
            do {
                // Before `startProcessing()`, as UIKit drops merchant UI raised during its transition.
                try await checkoutScope.invokeBeforePaymentCreate(paymentMethodType: paymentMethodType)
                try Task.checkCancellation()
            } catch {
                // Stopped before the payment started: the bank list comes back and no outcome is reported.
                guard error is CancellationError || Task.isCancelled else { throw error }
                internalState.status = .bankSelection
                return
            }

            checkoutScope.startProcessing(payingWith: self)

            await analyticsInteractor?.trackProcessingStarted(paymentMethodType)

            internalState.status = .redirecting

            let result = try await interactor.execute(paymentMethodType: paymentMethodType, issuer: bank.id)

            checkoutScope.startProcessing(payingWith: self)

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
