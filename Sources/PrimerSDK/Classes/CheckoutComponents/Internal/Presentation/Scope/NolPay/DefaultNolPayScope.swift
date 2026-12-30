//
//  DefaultNolPayScope.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
@MainActor
final class DefaultNolPayScope: PrimerPaymentMethodScope, ObservableObject, LogReporter {

    private(set) var presentationContext: PresentationContext

    var dismissalMechanism: [DismissalMechanism] {
        checkoutScope?.dismissalMechanism ?? []
    }

    var state: AsyncStream<PrimerNolPayState> {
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

    private let paymentMethodType = NolPayPaymentMethod.paymentMethodType
    private weak var checkoutScope: DefaultCheckoutScope?
    private let repository: NolPayRepository
    private let analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol?

    @Published private var internalState = PrimerNolPayState()

    private var task: Task<Void, Never>?
    private var hasStarted = false
    private var hasTapped = false
    private var validPhoneNumber: NolPayPhoneNumber?
    private var linkToken: String?
    private var selectedCard: String?

    init(
        checkoutScope: DefaultCheckoutScope,
        presentationContext: PresentationContext = .fromPaymentSelection,
        repository: NolPayRepository,
        analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol? = nil
    ) {
        self.checkoutScope = checkoutScope
        self.presentationContext = presentationContext
        self.repository = repository
        self.analyticsInteractor = analyticsInteractor
    }

    func start() {
        guard !hasStarted, task == nil else { return }
        hasStarted = true
        internalState = PrimerNolPayState(step: repository.isNFCAvailable ? .phoneNumber : .nfcUnavailable)
    }

    func prepareForReentry() {
        hasStarted = false
    }

    func updatePhoneNumber(_ phoneNumber: String) {
        internalState.phoneNumber = phoneNumber
        internalState.errorMessage = nil
    }

    func updateOtpCode(_ otpCode: String) {
        internalState.otpCode = otpCode
        internalState.errorMessage = nil
    }

    /// Looks up the phone number's cards, links the scanned card, or pays again after a failure.
    func submit() {
        switch internalState.step {
        case .phoneNumber: run(loadCards)
        case .otp: run(linkCard)
        // A retry whose decision a swipe dropped is back on the cards, and the error screen may retry again.
        case .cards, .failure: if let selectedCard { selectCard(selectedCard) }
        default: break
        }
    }

    func selectCard(_ cardNumber: String) {
        selectedCard = cardNumber
        run { [self] in await pay(with: cardNumber) }
    }

    func linkNewCard() {
        run(startLinking)
    }

    func cancel() {
        stopUnstartedPayment()
        repository.cancelPolling()
        checkoutScope?.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
    }

    func onBack() {
        guard presentationContext.shouldShowBackButton else { return }
        stopUnstartedPayment()
        repository.cancelPolling()
        checkoutScope?.checkoutNavigator.navigateBack()
    }

    func checkoutDidClose() {
        // The tap commits the payment, so it polls, resumes and reports its outcome after the close.
        guard !hasTapped else { return }
        // The repository checks this task before it creates, taps or polls.
        task?.cancel()
        repository.cancelPolling()
    }

    /// Cancel and Back are on screen only until the payment starts, so a `.paying` step here can still be stopped.
    private func stopUnstartedPayment() {
        if internalState.step == .paying { task?.cancel() }
    }

    private func run(_ work: @escaping () async -> Void) {
        guard task == nil else { return }
        task = Task { [self] in
            await work()
            task = nil
        }
    }

    private func loadCards() async {
        internalState.isLoading = true
        defer { internalState.isLoading = false }
        do {
            guard let phoneNumber = try await repository.validatePhoneNumber(internalState.phoneNumber) else {
                internalState.errorMessage = CheckoutComponentsStrings.enterValidPhoneNumber
                return
            }
            validPhoneNumber = phoneNumber
            try await showCards(for: phoneNumber)
        } catch {
            fail(error)
        }
    }

    private func showCards(for phoneNumber: NolPayPhoneNumber) async throws {
        internalState.cards = try await repository.linkedCards(for: phoneNumber)
        internalState.step = .cards
    }

    private func startLinking() async {
        guard let phoneNumber = validPhoneNumber else { return }
        internalState.step = .linking
        internalState.errorMessage = nil
        do {
            linkToken = try await repository.startLinking(for: phoneNumber)
            internalState.otpCode = ""
            internalState.step = .otp
        } catch {
            linkFailed(error)
        }
    }

    private func linkCard() async {
        guard let phoneNumber = validPhoneNumber, let linkToken else { return }
        guard internalState.otpCode.isValidOTP else {
            internalState.errorMessage = CheckoutComponentsStrings.otpCodeInvalid
            return
        }
        internalState.isLoading = true
        defer { internalState.isLoading = false }
        do {
            try await repository.linkCard(otp: internalState.otpCode, linkToken: linkToken)
            try await showCards(for: phoneNumber)
        } catch {
            linkFailed(error)
        }
    }

    private func linkFailed(_ error: Error) {
        logger.error(message: "Nol Pay card linking failed: \(error.localizedDescription)")
        internalState.step = .cards
        internalState.errorMessage = CheckoutComponentsStrings.nolPayLinkFailed
    }

    private func pay(with cardNumber: String) async {
        guard let checkoutScope, let phoneNumber = validPhoneNumber else { return }
        defer { hasTapped = false }
        internalState.step = .paying
        internalState.errorMessage = nil

        do {
            do {
                // Before `startProcessing()`, as UIKit drops merchant UI raised during its transition.
                try await checkoutScope.invokeBeforePaymentCreate(paymentMethodType: paymentMethodType)
                try Task.checkCancellation()
            } catch {
                // Stopped before the payment started: the cards come back and no outcome is reported.
                guard error is CancellationError || Task.isCancelled else { throw error }
                internalState.step = .cards
                return
            }
            checkoutScope.startProcessing(payingWith: self)
            await analyticsInteractor?.trackProcessingStarted(paymentMethodType)

            let payment = try await repository.createPayment(cardNumber: cardNumber, phoneNumber: phoneNumber)
            let result = try await PaymentFailure.attaching(payment.checkoutData) {
                try await repository.requestPayment(payment, cardNumber: cardNumber)
                hasTapped = true
                return try await repository.completePayment(payment)
            }

            internalState.step = .success
            checkoutScope.handlePaymentSuccess(result)
        } catch {
            let failure = PaymentFailure(unwrapping: error)
            // Also after a close, so the processing route ends and nothing keeps the checkout waiting.
            if case .cancelled = failure.error {
                logger.debug(message: "Nol Pay payment cancelled")
                checkoutScope.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
                return
            }
            checkoutScope.startProcessing(payingWith: self)
            internalState.step = .failure(failure.error.localizedDescription)
            checkoutScope.handlePaymentError(failure.error, checkoutData: failure.checkoutData)
        }
    }

    private func fail(_ error: Error) {
        // A lookup the shopper left must not put its error over what they do next.
        guard checkoutScope?.navigationState == .paymentMethod(paymentMethodType) else {
            hasStarted = false
            return
        }
        let primerError = error as? PrimerError ?? .unknown(message: error.localizedDescription)
        internalState.step = .failure(primerError.localizedDescription)
        checkoutScope?.handlePaymentError(primerError)
    }
}
