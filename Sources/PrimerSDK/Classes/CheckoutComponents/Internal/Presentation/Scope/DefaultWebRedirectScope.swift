//
//  DefaultWebRedirectScope.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
@MainActor
final class DefaultWebRedirectScope: PrimerWebRedirectScope, ObservableObject, LogReporter {

    let paymentMethodType: String

    private(set) var presentationContext: PresentationContext

    var dismissalMechanism: [DismissalMechanism] {
        checkoutScope?.dismissalMechanism ?? []
    }

    var state: AsyncStream<PrimerWebRedirectState> {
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

    var screen: WebRedirectScreenComponent?
    var payButton: WebRedirectButtonComponent?
    var submitButtonText: String?

    private weak var checkoutScope: DefaultCheckoutScope?
    private let processWebRedirectInteractor: ProcessWebRedirectPaymentInteractor
    private let accessibilityService: AccessibilityAnnouncementService?
    private let analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol?
    private let repository: PollingCancelling?

    @Published private var internalState: PrimerWebRedirectState

    private var paymentTask: Task<Void, Never>?
    private var hasStarted = false

    init(
        paymentMethodType: String,
        checkoutScope: DefaultCheckoutScope,
        presentationContext: PresentationContext = .fromPaymentSelection,
        processWebRedirectInteractor: ProcessWebRedirectPaymentInteractor,
        accessibilityService: AccessibilityAnnouncementService? = nil,
        analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol? = nil,
        repository: PollingCancelling? = nil,
        paymentMethod: CheckoutPaymentMethod? = nil,
        surchargeAmount: String? = nil
    ) {
        self.paymentMethodType = paymentMethodType
        self.checkoutScope = checkoutScope
        self.presentationContext = presentationContext
        self.processWebRedirectInteractor = processWebRedirectInteractor
        self.accessibilityService = accessibilityService
        self.analyticsInteractor = analyticsInteractor
        self.repository = repository
        internalState = PrimerWebRedirectState(
            status: .idle,
            paymentMethod: paymentMethod,
            surchargeAmount: surchargeAmount
        )
    }

    // Selecting a web-redirect method auto-launches the redirect — no intermediate "Continue" tap
    // (Android parity). `prepareForReentry()` resets the one-shot guard for clean re-selection;
    // a reset that lands while a run is in flight takes effect once that run ends.
    func start() {
        guard !hasStarted, paymentTask == nil else { return }
        hasStarted = true
        submit()
    }

    func prepareForReentry() {
        hasStarted = false
    }

    func submit() {
        guard paymentTask == nil else { return }
        repository?.resetCancellation()
        paymentTask = Task {
            await performPayment()
            paymentTask = nil
        }
    }

    func cancel() {
        // Stop the run and any in-flight polling before resetting state
        paymentTask?.cancel()
        repository?.cancelPolling(paymentMethodType: paymentMethodType)
        internalState.status = .idle
        checkoutScope?.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
    }

    func checkoutDidClose() {
        // The run checks this before each step, so it creates no payment, opens no page and starts no polling.
        paymentTask?.cancel()
        repository?.cancelPolling(paymentMethodType: paymentMethodType)
    }

    func onBack() {
        if presentationContext.shouldShowBackButton {
            checkoutScope?.checkoutNavigator.navigateBack()
        }
    }

    private func performPayment() async {
        // Capture strong reference to checkoutScope before Safari opens
        // Safari redirect causes SwiftUI views to go off-screen, releasing weak references
        guard let checkoutScope else { return }

        internalState.status = .loading

        accessibilityService?.announceStateChange(CheckoutComponentsStrings.a11yWebRedirectLoading)

        do {
            // The merchant gate runs before any navigation: `startProcessing()` presents the processing
            // screen, and UIKit drops merchant UI raised from the callback while that transition is live.
            do {
                try await checkoutScope.invokeBeforePaymentCreate(paymentMethodType: paymentMethodType)
            } catch is CancellationError {
                // A refused run never paid, so picking the method again must start it.
                hasStarted = false
                internalState.status = .idle
                return
            }

            checkoutScope.startProcessing(payingWith: self)

            await analyticsInteractor?.trackProcessingStarted(paymentMethodType)

            internalState.status = .redirecting
            accessibilityService?.announceStateChange(CheckoutComponentsStrings.a11yWebRedirectRedirecting)

            let result = try await processWebRedirectInteractor.execute(paymentMethodType: paymentMethodType)

            // Show checkout processing screen to avoid WebRedirectScreen flash when returning from Safari
            checkoutScope.startProcessing(payingWith: self)

            internalState.status = .polling
            accessibilityService?.announceStateChange(CheckoutComponentsStrings.a11yWebRedirectPolling)

            internalState.status = .success
            accessibilityService?.announceStateChange(CheckoutComponentsStrings.a11yWebRedirectSuccess)

            checkoutScope.handlePaymentSuccess(result)

        } catch {
            let failure = PaymentFailure(unwrapping: error)

            // User cancellation returns to the method list (or dismisses when presented directly),
            // never a payment failure.
            if case .cancelled = failure.error {
                logger.debug(message: "performPayment cancelled by user")
                checkoutScope.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
                return
            }

            // Show checkout processing screen to avoid WebRedirectScreen flash when returning from Safari
            checkoutScope.startProcessing(payingWith: self)

            let errorMessage = extractUserFriendlyErrorMessage(from: error)
            internalState.status = .failure(errorMessage)
            accessibilityService?.announceError(CheckoutComponentsStrings.a11yWebRedirectFailure(errorMessage))

            checkoutScope.handlePaymentError(failure.error, checkoutData: failure.checkoutData)
        }
    }

    private func extractUserFriendlyErrorMessage(from error: Error) -> String {
        ((error as? PaymentFailure)?.cause ?? error).localizedDescription
    }
}
