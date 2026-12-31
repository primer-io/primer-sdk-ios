//
//  DefaultBackendDrivenScope.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

enum BackendDrivenState: Equatable {
    case idle
    case loading
    case showingSchema
}

/// A method that asks the merchant as it opens and has no pay button, so a decision a dragged-back swipe dropped is asked again at once.
@MainActor
protocol AsksMerchantOnOpening: AnyObject {
    /// The run the close dropped; the method starts again once it ended.
    var activeRun: Task<Void, Never>? { get }
    /// A close that started drops the merchant's decision, so the run that waits on it ends without a logged end.
    func closeDropsDecision()
    /// Starts the dropped run again as it was started, so a saved method pays with its token again.
    func restartDroppedRun()
}

@available(iOS 16.0, *)
@MainActor
final class DefaultBackendDrivenScope: PrimerPaymentMethodScope, ObservableObject, LogReporter, AsksMerchantOnOpening {

    typealias FlowFactory = (PrimerPaymentMethod) -> BackendDrivenCheckoutFlow

    let paymentMethodType: String
    let presentationContext: PresentationContext

    var dismissalMechanism: [DismissalMechanism] {
        checkoutScope?.dismissalMechanism ?? []
    }

    var state: AsyncStream<BackendDrivenState> {
        AsyncStream { continuation in
            let task = Task { @MainActor in
                for await state in $internalState.values {
                    continuation.yield(state)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    var logo: UIImage? { config?.logo }

    @Published private(set) var internalState: BackendDrivenState = .idle

    private weak var checkoutScope: DefaultCheckoutScope?
    private let makeFlow: FlowFactory
    private var flow: BackendDrivenCheckoutFlow?
    private var flowTask: Task<Void, Never>?
    private var hasStarted = false
    private var isStopped = false
    private var hasClosed = false
    /// The shopper left the running flow before its pay request, so it only unwinds and reports nothing.
    private var hasLeftRun = false
    private var schemaWaiter: CheckedContinuation<Void, Never>?
    private(set) var startedToken: String?

    var activeRun: Task<Void, Never>? { flowTask }

    /// The running flow keeps the shopper from its pay request on, so a close does not stop the payment.
    var holdsShopper: Bool { flow?.holdsShopper == true }

    private var isOnScreen: Bool { checkoutScope?.navigationState == .paymentMethod(paymentMethodType) }

    /// Another payment runs. In an open checkout also: it succeeded, the merchant decides on it, or another method is open.
    private var isScreenTaken: Bool {
        guard let checkoutScope, !checkoutScope.isPaymentInProgress else { return true }
        // The relay of a closed checkout ends only on a navigation change.
        guard !hasClosed else { return false }
        guard !checkoutScope.isAwaitingPaymentDecision, !checkoutScope.isLaunchingPaymentMethod, !checkoutScope.hasPaid else { return true }
        return switch checkoutScope.navigationState {
        case .cvvRecapture: true
        case let .paymentMethod(type): type != paymentMethodType
        default: false
        }
    }

    private var config: PrimerPaymentMethod? {
        PrimerAPIConfiguration.paymentMethodConfigs?.first { $0.type == paymentMethodType }
    }

    init(
        paymentMethodType: String,
        checkoutScope: DefaultCheckoutScope,
        presentationContext: PresentationContext = .fromPaymentSelection,
        makeFlow: @escaping FlowFactory = { BackendDrivenCheckoutFlow(config: $0) }
    ) {
        self.paymentMethodType = paymentMethodType
        self.checkoutScope = checkoutScope
        self.presentationContext = presentationContext
        self.makeFlow = makeFlow
    }

    func start() {
        start(paymentInstrumentTokenId: nil)
    }

    func start(paymentInstrumentTokenId: String?) {
        guard !hasStarted, flowTask == nil || hasLeftRun else { return }
        hasStarted = true
        startedToken = paymentInstrumentTokenId
        // The left run can still show its setup screen, and the new run waits for its own one to appear.
        internalState = .loading
        // A run the shopper left starts this one once it ended.
        run(paymentInstrumentTokenId: paymentInstrumentTokenId)
    }

    func prepareForReentry() {
        hasStarted = false
        guard let flowTask, flow?.hasRequestedPayment != true else { return endRunWaitingForItsScreen() }
        hasLeftRun = true
        flowTask.cancel()
        resumeSchemaWaiter()
    }

    func closeDropsDecision() {
        flow?.isDroppedByCheckout = true
    }

    func restartDroppedRun() {
        start(paymentInstrumentTokenId: startedToken)
    }

    func submit() {
        run(paymentInstrumentTokenId: nil)
    }

    func cancel() {
        guard let flowTask, !hasLeftRun else { return returnToSelection() }
        Task {
            guard await flow?.leave() ?? true else { return }
            flowTask.cancel()
            resumeSchemaWaiter()
        }
    }

    /// A payment past its pay request runs on until it needs a screen, and its outcome still reaches the app, as in the Drop-in.
    func checkoutDidClose() {
        hasClosed = true
        guard !holdsShopper else { return endRunWaitingForItsScreen() }
        isStopped = true
        flowTask?.cancel()
        resumeSchemaWaiter()
    }

    func applyEvent(_ event: CodableValue) async throws {
        try await flow?.applyEvent(event)
    }

    func schemaDidAppear() {
        resumeSchemaWaiter()
    }

    private func run(paymentInstrumentTokenId: String?) {
        guard flowTask == nil else { return }
        flowTask = Task {
            await runFlow(paymentInstrumentTokenId: paymentInstrumentTokenId)
            flowTask = nil
            guard hasLeftRun else { return }
            hasLeftRun = false
            if hasStarted, !hasClosed { run(paymentInstrumentTokenId: startedToken) }
        }
    }

    private func runFlow(paymentInstrumentTokenId: String?) async {
        guard let checkoutScope else { return }
        guard let config else {
            return checkoutScope.handlePaymentError(PrimerError.invalidValue(key: "paymentMethodType", value: paymentMethodType))
        }
        let flow = makeFlow(config)
        self.flow = flow
        internalState = .loading
        defer { internalState = .idle }

        let host = BackendDrivenCheckoutFlow.Host(
            willCreatePayment: { [paymentMethodType] in
                // The pay request goes out even from a cancelled task, so a method left or closed before or during the gate stops here.
                try Task.checkCancellation()
                try await checkoutScope.invokeBeforePaymentCreate(paymentMethodType: paymentMethodType)
                try Task.checkCancellation()
            },
            presentUI: { [weak self] in await self?.presentSchema() ?? false },
            dismissUI: { [weak self] in self?.internalState = .loading }
        )

        let outcome = await flow.run(vaultedPaymentMethodId: paymentInstrumentTokenId, host: host)
        // Before the outcome, so a close that relays it sees the flow no longer hold the shopper.
        self.flow = nil
        switch outcome {
        case let .paid(payment):
            checkoutScope.handlePaymentSuccess(PaymentResult(
                paymentId: payment?.id ?? "",
                status: PaymentStatus(checkoutDataStatus: payment?.status),
                paymentMethodType: paymentMethodType
            ))
        case let .failed(error):
            if case .cancelled = error as? PrimerError {
                guard !isStopped else { return }
                // Refused for a running payment: returning to the list would take that one off the screen.
                if checkoutScope.isPaymentInProgress { return prepareForReentry() }
                // A swipe can still be dragged back, so only a finished close ends the checkout; the next start asks again.
                let wasDroppedByClose = checkoutScope.takeDecisionDroppedByClose(of: paymentMethodType)
                guard !hasLeftRun else { return }
                if wasDroppedByClose { return hasStarted = false }
                // The shopper may pay on another screen by now. After a close this change only tells the relay that nothing is owed.
                guard isOnScreen || hasClosed && !checkoutScope.isPaymentInProgress else { return hasStarted = false }
                return returnToSelection()
            }
            guard !hasLeftRun else { return }
            checkoutScope.handlePaymentError(
                error as? PrimerError ?? PrimerError.unknown(message: error.localizedDescription),
                keepsScreen: isScreenTaken
            )
        }
    }

    private func presentSchema() async -> Bool {
        // The shopper left, so no view will show this screen and the run would wait for it forever.
        guard !hasClosed, !hasLeftRun, isOnScreen else {
            flowTask?.cancel()
            return true
        }
        guard internalState != .showingSchema else { return false }
        internalState = .showingSchema
        await withCheckedContinuation { schemaWaiter = $0 }
        return true
    }

    private func endRunWaitingForItsScreen() {
        guard schemaWaiter != nil else { return }
        flowTask?.cancel()
        resumeSchemaWaiter()
    }

    private func resumeSchemaWaiter() {
        schemaWaiter?.resume()
        schemaWaiter = nil
    }

    private func returnToSelection() {
        checkoutScope?.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
    }
}
