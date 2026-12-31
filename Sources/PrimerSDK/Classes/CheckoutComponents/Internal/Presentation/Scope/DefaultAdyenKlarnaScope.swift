//
//  DefaultAdyenKlarnaScope.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
@MainActor
final class DefaultAdyenKlarnaScope: PrimerAdyenKlarnaScope, ObservableObject, LogReporter {

    let paymentMethodType: String

    private(set) var presentationContext: PresentationContext

    var dismissalMechanism: [DismissalMechanism] {
        checkoutScope?.dismissalMechanism ?? []
    }

    var state: AsyncStream<PrimerAdyenKlarnaState> {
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

    var screen: AdyenKlarnaScreenComponent?
    var payButton: AdyenKlarnaButtonComponent?
    var submitButtonText: String?

    private weak var checkoutScope: DefaultCheckoutScope?
    private let interactor: ProcessAdyenKlarnaPaymentInteractor
    private let accessibilityService: AccessibilityAnnouncementService?
    private let analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol?
    private let repository: AdyenKlarnaRepository?

    @Published private var internalState: PrimerAdyenKlarnaState

    private var paymentTask: Task<Void, Never>?
    private var hasStarted = false
    /// Fetched before the method opens, so `start()` does not fetch them again, nor retry a failed fetch.
    private var prefetchedOptions: Result<[AdyenKlarnaPaymentOption], Error>?

    init(
        paymentMethodType: String = PrimerPaymentMethodType.adyenKlarna.rawValue,
        checkoutScope: DefaultCheckoutScope,
        presentationContext: PresentationContext = .fromPaymentSelection,
        interactor: ProcessAdyenKlarnaPaymentInteractor,
        accessibilityService: AccessibilityAnnouncementService? = nil,
        analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol? = nil,
        repository: AdyenKlarnaRepository? = nil,
        paymentMethod: CheckoutPaymentMethod? = nil,
        surchargeAmount: String? = nil
    ) {
        self.paymentMethodType = paymentMethodType
        self.checkoutScope = checkoutScope
        self.presentationContext = presentationContext
        self.interactor = interactor
        self.accessibilityService = accessibilityService
        self.analyticsInteractor = analyticsInteractor
        self.repository = repository
        internalState = PrimerAdyenKlarnaState(
            paymentMethod: paymentMethod,
            surchargeAmount: surchargeAmount
        )
    }

    func start() {
        guard !hasStarted, paymentTask == nil else { return }
        hasStarted = true
        // The fetch counts as the payment run: with a single option it pays from inside it.
        paymentTask = Task { [self] in
            await loadPaymentOptions()
            paymentTask = nil
        }
    }

    func prepareForReentry() {
        hasStarted = false
        prefetchedOptions = nil
    }

    /// With a single option, opening the method pays at once, so the checkout asks the merchant before it opens.
    func hasSingleOption() async -> Bool {
        do {
            prefetchedOptions = .success(try await interactor.fetchPaymentOptions())
        } catch {
            prefetchedOptions = .failure(error)
        }
        return (try? prefetchedOptions?.get())?.count == 1
    }

    func selectOption(_ option: AdyenKlarnaPaymentOption) {
        internalState.selectedOption = option
        submit()
    }

    func submit() {
        guard internalState.selectedOption != nil, paymentTask == nil else { return }
        paymentTask = Task { [self] in
            await performPayment()
            paymentTask = nil
        }
    }

    func cancel() {
        repository?.cancelPolling(paymentMethodType: paymentMethodType)
        internalState.status = .idle
        checkoutScope?.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
    }

    func checkoutDidClose() {
        // The run checks this before each step, so it creates no payment, opens no page and does not resume.
        paymentTask?.cancel()
        repository?.cancelPolling(paymentMethodType: paymentMethodType)
    }

    func onBack() {
        if presentationContext.shouldShowBackButton {
            checkoutScope?.checkoutNavigator.navigateBack()
        }
    }

    // MARK: - Private

    private func loadPaymentOptions() async {
        internalState.status = .loading

        let result: Result<[AdyenKlarnaPaymentOption], Error>
        do {
            result = .success(try await paymentOptions())
        } catch {
            result = .failure(error)
        }

        // The shopper may have left while the options loaded; picking the method again fetches them anew.
        guard case .paymentMethod(paymentMethodType, _)? = checkoutScope?.checkoutNavigator.checkoutCoordinator.currentRoute else {
            hasStarted = false
            return
        }

        do {
            let options = try result.get()

            guard !options.isEmpty else {
                let error = PrimerError.invalidValue(
                    key: "paymentOptions",
                    reason: "No Klarna payment options available"
                )
                ErrorHandler.handle(error: error)
                internalState.status = .failure(error.localizedDescription)
                checkoutScope?.handlePaymentError(error)
                return
            }

            internalState.paymentOptions = options

            if options.count == 1 {
                internalState.selectedOption = options[0]
                await performPayment()
            } else {
                internalState.status = .optionSelection
            }
        } catch {
            let primerError = error as? PrimerError ?? PrimerError.unknown(message: error.localizedDescription)
            if case .cancelled = primerError {
                logger.debug(message: "loadPaymentOptions cancelled by user")
                checkoutScope?.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
                return
            }
            internalState.status = .failure(extractUserFriendlyErrorMessage(from: error))
            checkoutScope?.handlePaymentError(primerError)
        }
    }

    private func paymentOptions() async throws -> [AdyenKlarnaPaymentOption] {
        defer { prefetchedOptions = nil }
        if let prefetchedOptions { return try prefetchedOptions.get() }
        return try await interactor.fetchPaymentOptions()
    }

    private func performPayment() async {
        guard let checkoutScope else { return }
        guard let selectedOption = internalState.selectedOption else { return }

        internalState.status = .submitting

        do {
            // The merchant gate runs before any navigation: `startProcessing()` presents the processing
            // screen, and UIKit drops merchant UI raised from the callback while that transition is live.
            do {
                try await checkoutScope.invokeBeforePaymentCreate(paymentMethodType: paymentMethodType)
            } catch is CancellationError {
                internalState.status = .optionSelection
                return
            }

            checkoutScope.startProcessing(payingWith: self)

            await analyticsInteractor?.trackProcessingStarted(paymentMethodType)

            internalState.status = .redirecting

            let result = try await interactor.execute(selectedOption: selectedOption)

            checkoutScope.startProcessing(payingWith: self)

            internalState.status = .polling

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
            internalState.status = .failure(extractUserFriendlyErrorMessage(from: error))
            checkoutScope.handlePaymentError(failure.error, checkoutData: failure.checkoutData)
        }
    }

    private func extractUserFriendlyErrorMessage(from error: Error) -> String {
        if let primerError = error as? PrimerError {
            return primerError.localizedDescription
        }
        return error.localizedDescription
    }
}
