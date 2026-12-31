//
//  PrimerCheckoutPresenter.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

/// Delegate protocol for CheckoutComponents result handling
@available(iOS 15.0, *)
public protocol PrimerCheckoutPresenterDelegate: AnyObject {
    /// Called when payment is successful
    /// - Parameter result: The payment result containing payment ID, status, and other details
    func primerCheckoutPresenterDidCompleteWithSuccess(_ result: PaymentResult)

    /// Called once per failed attempt, including a failed initialization. The sheet stays open while
    /// the SDK error screen offers a retry.
    /// - Parameter checkoutData: The payment id and order id when the payment was created before failing,
    ///   `nil` otherwise. See `PrimerCheckoutState.failure`.
    func primerCheckoutPresenterDidFailWithError(_ error: PrimerError, checkoutData: PrimerCheckoutData?)

    /// Called when the shopper or `dismiss()` closes the checkout without a success. Not called when a failure closes the
    /// sheet because `isErrorScreenEnabled` is `false`. If a payment continues after the close, its outcome can still follow.
    func primerCheckoutPresenterDidDismiss()
}

/// UIKit entry point for CheckoutComponents SDK
///
/// This class provides UIKit-friendly APIs for presenting the CheckoutComponents UI from view controllers.
/// It acts as a bridge between UIKit apps and the underlying SwiftUI implementation (PrimerCheckout).
/// For pure SwiftUI apps, use PrimerCheckout directly instead of this class.
@available(iOS 15.0, *)
@MainActor
@objc public final class PrimerCheckoutPresenter: NSObject {

    // MARK: - Singleton

    @objc public static let shared = PrimerCheckoutPresenter()

    // MARK: - Properties

    /// Navigator of the active checkout. Read on interactive dismissal to learn which screen the shopper
    /// left, so a swipe on the success screen still reports the captured payment.
    var activeNavigator: CheckoutNavigator?

    /// Set once the presentation ended with a success, a dismissal or a failure that closed the sheet.
    /// A swipe on the result screen and the screen's own auto-dismiss must not both report it.
    /// A failure the error screen shows does not set it: the shopper can still retry.
    var hasDeliveredResult = false

    /// The currently active UIViewController hosting the SwiftUI checkout view
    /// This will always be a PrimerSwiftUIBridgeViewController that wraps the PrimerCheckout SwiftUI view
    weak var activeCheckoutController: UIViewController?

    /// Flag to prevent multiple simultaneous presentations
    private var isPresentingCheckout = false

    /// Receives `presentationControllerDidDismiss` for the active sheet without exposing the presenter
    /// itself as a `UIAdaptivePresentationControllerDelegate`.
    private var dismissalObserver: SheetDismissalObserver?

    private let logger = PrimerLogging.shared.logger

    public weak var delegate: PrimerCheckoutPresenterDelegate?

    // MARK: - Private Init

    override private init() {
        super.init()
    }

    // MARK: - Public API

    /// Present the CheckoutComponents UI
    /// - Parameters:
    ///   - clientToken: The client token for the session
    ///   - viewController: The view controller to present from
    ///   - completion: Optional completion handler
    @objc public static func presentCheckout(
        clientToken: String,
        from viewController: UIViewController,
        completion: (() -> Void)? = nil
    ) {
        presentCheckout(
            clientToken: clientToken,
            from: viewController,
            primerSettings: PrimerSettings.current,
            completion: completion
        )
    }

    /// Present the CheckoutComponents UI
    /// - Parameters:
    ///   - clientToken: The client token for the session
    ///   - viewController: The view controller to present from
    ///   - primerSettings: Configuration settings to apply for this checkout session
    ///   - completion: Optional completion handler
    ///   - onShippingAddressChange: Express Checkout shipping options for the shopper's address
    ///   - onShippingOptionChange: Express Checkout commit of the selected option
    ///   - onBeforePaymentCreate: Called before each payment is created. Answer to continue, optionally with an
    ///     idempotency key, or to abort. If the sheet closes before you answer, the decision drops and no payment starts.
    ///     An answer while the shopper still drags the sheet can start the payment.
    /// - Note: This method is not @objc compatible due to PrimerSettings parameter. For Objective-C, use the overload without settings parameter.
    public static func presentCheckout(
        clientToken: String,
        from viewController: UIViewController,
        primerSettings: PrimerSettings,
        completion: (() -> Void)? = nil,
        onShippingAddressChange: ShippingAddressChangeHandler? = nil,
        onShippingOptionChange: ShippingOptionChangeHandler? = nil,
        onBeforePaymentCreate: BeforePaymentCreateHandler? = nil
    ) {
        shared.presentCheckout(
            clientToken: clientToken,
            from: viewController,
            primerSettings: primerSettings,
            primerTheme: PrimerCheckoutTheme(),
            handlers: CheckoutHandlers(
                onBeforePaymentCreate: onBeforePaymentCreate,
                onShippingAddressChange: onShippingAddressChange,
                onShippingOptionChange: onShippingOptionChange
            ),
            completion: completion
        )
    }

    /// Present the CheckoutComponents UI with full configuration
    /// - Parameters:
    ///   - clientToken: The client token for the session
    ///   - viewController: The view controller to present from
    ///   - primerSettings: Configuration settings to apply for this checkout session
    ///   - primerTheme: Theme configuration for design tokens
    ///   - completion: Optional completion handler
    ///   - onShippingAddressChange: Express Checkout shipping options for the shopper's address
    ///   - onShippingOptionChange: Express Checkout commit of the selected option
    ///   - onBeforePaymentCreate: Called before each payment is created. Answer to continue, optionally with an
    ///     idempotency key, or to abort. If the sheet closes before you answer, the decision drops and no payment starts.
    ///     An answer while the shopper still drags the sheet can start the payment.
    public static func presentCheckout(
        clientToken: String,
        from viewController: UIViewController,
        primerSettings: PrimerSettings,
        primerTheme: PrimerCheckoutTheme,
        completion: (() -> Void)? = nil,
        onShippingAddressChange: ShippingAddressChangeHandler? = nil,
        onShippingOptionChange: ShippingOptionChangeHandler? = nil,
        onBeforePaymentCreate: BeforePaymentCreateHandler? = nil
    ) {
        shared.presentCheckout(
            clientToken: clientToken,
            from: viewController,
            primerSettings: primerSettings,
            primerTheme: primerTheme,
            handlers: CheckoutHandlers(
                onBeforePaymentCreate: onBeforePaymentCreate,
                onShippingAddressChange: onShippingAddressChange,
                onShippingOptionChange: onShippingOptionChange
            ),
            completion: completion
        )
    }

    /// Dismiss the CheckoutComponents UI
    ///
    /// A payment that the SDK cannot stop, such as a card payment or Apple Pay after authorization, continues. The delegate
    /// gets `primerCheckoutPresenterDidDismiss()`, and also that payment's success or failure when it ends. A web redirect
    /// other than PayPal, or a wait for the shopper's app or a QR code, stops. No outcome follows, unless the request that
    /// creates or resumes the payment is already under way.
    /// - Parameters:
    ///   - animated: Has no effect. The dismissal is always animated.
    ///   - completion: Optional completion handler
    @objc public static func dismiss(
        animated: Bool = true,
        completion: (() -> Void)? = nil
    ) {
        shared.dismiss(animated: animated, completion: completion)
    }

    // MARK: - Instance Methods

    // MARK: - Sheet Configuration

    private enum SheetSizing {
        static let minimumHeight: CGFloat = 200
        static let maximumScreenRatio: CGFloat = 0.9
    }

    /// Configure sheet presentation for the bridge controller
    /// - Parameters:
    ///   - controller: The view controller to configure
    ///   - settings: The settings to use for configuration
    private func configureSheetPresentation(
        for controller: UIViewController, settings: PrimerSettings
    ) {
        controller.modalPresentationStyle = .pageSheet

        let dismissalMechanism = settings.uiOptions.dismissalMechanism

        // isModalInPresentation = true DISABLES gestures (prevents accidental dismissal)
        // isModalInPresentation = false ENABLES gestures (allows dismissal)
        let gesturesEnabled = dismissalMechanism.contains(.gestures)
        controller.isModalInPresentation = !gesturesEnabled

        guard let sheet = controller.sheetPresentationController else { return }

        if let primerBridge = controller as? PrimerSwiftUIBridgeViewController {
            primerBridge.customSheetPresentationController = sheet
        }

        if #available(iOS 16.0, *) {
            let customDetent = UISheetPresentationController.Detent.custom { [weak controller] context in
                guard let controller else { return context.maximumDetentValue }
                // The fitting height already includes the bottom safe area, and the sheet adds it on top of a detent.
                let contentHeight = controller.preferredContentSize.height - controller.view.safeAreaInsets.bottom
                let maxHeight = context.maximumDetentValue
                // Allow content to determine height, but cap at maximum
                return min(
                    max(contentHeight, SheetSizing.minimumHeight), maxHeight * SheetSizing.maximumScreenRatio)
            }
            sheet.detents = [customDetent, .large()]
            sheet.selectedDetentIdentifier = customDetent.identifier
        } else {
            // Fallback for iOS 15: use standard detents
            sheet.detents = [.medium(), .large()]
        }
        // Show grabber when gestures are enabled, hide when disabled
        sheet.prefersGrabberVisible = gesturesEnabled
        sheet.prefersScrollingExpandsWhenScrolledToEdge = false
        sheet.largestUndimmedDetentIdentifier = .medium
    }

    /// Internal method for dismissing checkout (used by CheckoutCoordinator)
    func dismissCheckout() {
        dismissDirectly()
    }

    func handlePaymentSuccess(_ result: PaymentResult) {
        logger.info(message: "Payment completed: \(result.paymentId)")

        dismissDirectly { [weak self] in
            self?.deliverSuccess(result)
        }
    }

    /// Reports every failed attempt. The sheet closes only when no SDK error screen offers a retry.
    func handlePaymentFailure(
        _ error: PrimerError, checkoutData: PrimerCheckoutData? = nil, closesCheckout: Bool = true
    ) {
        logger.error(message: "Payment failed: \(error)")

        guard closesCheckout else { return deliverFailure(error, checkoutData: checkoutData) }
        dismissDirectly { [weak self] in
            self?.deliverFailure(error, checkoutData: checkoutData, endsPresentation: true)
        }
    }

    /// - Parameter sessionId: The closing checkout's, so one that started during the close animation keeps its own.
    func handleCheckoutDismiss(endingSession sessionId: String? = nil) {
        guard !hasDeliveredResult else { return }
        hasDeliveredResult = true
        // Ended before the callback, as Drop-in does before primerDidDismiss.
        if PrimerInternal.shared.checkoutSessionId == sessionId { PrimerInternal.shared.checkoutSessionId = nil }
        delegate?.primerCheckoutPresenterDidDismiss()
    }

    /// Reported once the sheet is gone, so the delegate can present a new checkout from the callback.
    func closeWithDismiss() {
        // Read now: closing the sheet clears the navigator.
        let sessionId = activeNavigator?.checkoutCoordinator.checkoutSessionId
        dismissDirectly { [weak self] in self?.handleCheckoutDismiss(endingSession: sessionId) }
    }

    /// As in the Drop-in, a payment under way keeps the sheet until its outcome, except its wait for the shopper's app.
    /// A swipe while the merchant gate waits closes the checkout, which drops the decision.
    var allowsInteractiveDismiss: Bool {
        guard let coordinator = activeNavigator?.checkoutCoordinator else { return true }
        // Apple Pay after authorization and ACH after the mandate complete off the processing screen.
        if coordinator.isCompletingPayment { return false }
        guard case .processing = coordinator.currentRoute else { return true }
        return coordinator.isAwaitingExternalCompletion
    }

    /// The shopper swiped the sheet away. UIKit reports this only for interactive dismissal, so the
    /// programmatic paths above never race it.
    func handleInteractiveDismiss() {
        let coordinator = activeNavigator?.checkoutCoordinator
        clearActiveCheckout()
        isPresentingCheckout = false
        reportClose(on: coordinator?.currentRoute, endingSession: coordinator?.checkoutSessionId)
    }

    /// A finished payment is a success; anything else is a dismiss, because a decline on the error screen
    /// already reached the delegate when it happened.
    private func reportClose(on route: CheckoutRoute?, endingSession sessionId: String?) {
        guard case let .success(result) = route else { return handleCheckoutDismiss(endingSession: sessionId) }
        logger.info(message: "Checkout dismissed on the success screen, reporting the success")
        deliverSuccess(result)
    }

    private func deliverSuccess(_ result: PaymentResult) {
        guard !hasDeliveredResult else { return }
        hasDeliveredResult = true
        guard let delegate else { return logger.error(message: "No delegate set for payment success") }
        delegate.primerCheckoutPresenterDidCompleteWithSuccess(result)
    }

    private func deliverFailure(_ error: PrimerError, checkoutData: PrimerCheckoutData?, endsPresentation: Bool = false) {
        guard !hasDeliveredResult else { return }
        // Latched before the callback, so a checkout presented from it reports its own outcome.
        hasDeliveredResult = endsPresentation
        guard let delegate else { return logger.error(message: "No delegate set for payment failure") }
        delegate.primerCheckoutPresenterDidFailWithError(error, checkoutData: checkoutData)
    }

    private func presentCheckout(
        clientToken: String,
        from viewController: UIViewController,
        primerSettings: PrimerSettings,
        primerTheme: PrimerCheckoutTheme,
        handlers: CheckoutHandlers,
        completion: (() -> Void)?
    ) {
        // A second checkout over a shown one would take its outcomes; one that is closing or gone makes way.
        let isShown = activeCheckoutController.map { $0.presentingViewController != nil && !$0.isBeingDismissed } == true
        guard !isPresentingCheckout, !isShown else {
            logger.debug(message: "Already presenting checkout")
            completion?()
            return
        }

        isPresentingCheckout = true
        hasDeliveredResult = false
        let navigator = CheckoutNavigator()
        activeNavigator = navigator

        Task { @MainActor in
            // SDK initialization is now handled automatically by PrimerCheckout
            let bridgeController = PrimerSwiftUIBridgeViewController.createForCheckoutComponents(
                clientToken: clientToken,
                settings: primerSettings,
                theme: primerTheme,
                navigator: navigator,
                presentationContext: .direct,
                integrationType: .uiKit,
                onCompletion: onCompletion(for: navigator, settings: primerSettings),
                handlers: handlers
            )

            activeCheckoutController = bridgeController

            configureSheetPresentation(for: bridgeController, settings: primerSettings)

            let observer = SheetDismissalObserver(
                shouldDismiss: { [weak self] in self?.allowsInteractiveDismiss ?? true },
                onDismiss: { [weak self] in self?.handleInteractiveDismiss() }
            )
            dismissalObserver = observer
            bridgeController.presentationController?.delegate = observer

            viewController.present(bridgeController, animated: true) { [weak self] in
                self?.isPresentingCheckout = false
                completion?()
            }
        }
    }

    /// Routes the events of the checkout presented with `navigator`.
    func onCompletion(for navigator: CheckoutNavigator, settings: PrimerSettings) -> (PrimerCheckoutState) -> Void {
        { [weak self] state in
            guard let self else { return }
            if navigator.checkoutCoordinator.owesOutcome { return deliverOwedOutcome(state, navigator.checkoutCoordinator) }
            // A closed checkout, such as a swiped success screen ending its timer, must not end a newer one.
            guard navigator === activeNavigator else { return }
            switch state {
            case let .success(paymentResult):
                handlePaymentSuccess(paymentResult)
            case let .failure(error, checkoutData):
                handlePaymentFailure(error, checkoutData: checkoutData, closesCheckout: !settings.uiOptions.isErrorScreenEnabled)
            default:
                closeWithDismiss()
            }
        }
    }

    /// Sent straight to the delegate, so it neither closes nor latches a checkout presented since.
    private func deliverOwedOutcome(_ state: PrimerCheckoutState, _ coordinator: CheckoutCoordinator) {
        switch state {
        case let .success(result):
            delegate?.primerCheckoutPresenterDidCompleteWithSuccess(result)
        case let .failure(error, checkoutData):
            delegate?.primerCheckoutPresenterDidFailWithError(error, checkoutData: checkoutData)
            // Another payment still runs behind the failed one.
            if coordinator.paymentOutlivesClose() { return }
        // The close stopped the payment, so there is no outcome to report.
        case .dismissed: break
        case .initializing, .ready: return
        }
        coordinator.owesOutcome = false
    }

    /// A payment under way, which `dismiss()` does not stop.
    private func isPaying(_ navigator: CheckoutNavigator) -> Bool {
        let coordinator = navigator.checkoutCoordinator
        if case .processing = coordinator.currentRoute { return true }
        return coordinator.isCompletingPayment || coordinator.paymentOutlivesClose()
    }

    // MARK: - Direct Dismissal

    func dismissDirectly(completion: (() -> Void)? = nil) {
        guard let controller = activeCheckoutController else {
            // The controller is held weakly and may already be gone; drop what it left behind.
            clearActiveCheckout()
            completion?()
            return
        }
        // From the app's controller, so a redirect page the sheet presents closes with it, as Drop-in hides its window.
        (controller.presentingViewController ?? controller).dismiss(animated: true) { [weak self] in
            // A checkout presented while this one closed keeps its own state.
            if self?.activeCheckoutController === controller { self?.clearActiveCheckout() }
            completion?()
        }
    }

    private func clearActiveCheckout() {
        activeCheckoutController = nil
        activeNavigator = nil
        dismissalObserver = nil
    }

    private func dismiss(animated: Bool, completion: (() -> Void)?) {
        guard activeCheckoutController != nil else {
            logger.debug(message: "No active checkout to dismiss")
            completion?()
            return
        }

        isPresentingCheckout = false
        // Read now: closing the sheet clears the navigator.
        let navigator = activeNavigator
        let route = navigator?.checkoutCoordinator.currentRoute
        let sessionId = navigator?.checkoutCoordinator.checkoutSessionId
        // As in the Drop-in, the close does not stop the payment, so its outcome still reaches the delegate.
        if let navigator, isPaying(navigator) { navigator.checkoutCoordinator.owesOutcome = true }

        dismissDirectly { [weak self] in
            self?.reportClose(on: route, endingSession: sessionId)
            completion?()
        }
    }

}

// MARK: - Convenience Methods

@available(iOS 15.0, *)
extension PrimerCheckoutPresenter {

    /// Present checkout with automatic view controller detection
    /// - Parameters:
    ///   - clientToken: The client token for the session
    ///   - completion: Optional completion handler
    @objc public static func presentCheckout(
        clientToken: String,
        completion: (() -> Void)? = nil
    ) {
        presentCheckout(
            clientToken: clientToken,
            primerSettings: PrimerSettings.current,
            completion: completion
        )
    }

    /// Present checkout with automatic view controller detection and custom settings
    /// - Parameters:
    ///   - clientToken: The client token for the session
    ///   - primerSettings: Configuration settings to apply for this checkout session
    ///   - completion: Optional completion handler
    ///   - onShippingAddressChange: Express Checkout shipping options for the shopper's address
    ///   - onShippingOptionChange: Express Checkout commit of the selected option
    ///   - onBeforePaymentCreate: Called before each payment is created. Answer to continue, optionally with an
    ///     idempotency key, or to abort. If the sheet closes before you answer, the decision drops and no payment starts.
    ///     An answer while the shopper still drags the sheet can start the payment.
    /// - Note: This method is not @objc compatible due to PrimerSettings parameter. For Objective-C, use the method that takes a UIViewController.
    public static func presentCheckout(
        clientToken: String,
        primerSettings: PrimerSettings,
        completion: (() -> Void)? = nil,
        onShippingAddressChange: ShippingAddressChangeHandler? = nil,
        onShippingOptionChange: ShippingOptionChangeHandler? = nil,
        onBeforePaymentCreate: BeforePaymentCreateHandler? = nil
    ) {
        guard let viewController = shared.findPresentingViewController() else {
            let error = PrimerError.unableToPresentPaymentMethod(
                paymentMethodType: "CheckoutComponents",
                reason: "No presenting view controller found"
            )

            shared.delegate?.primerCheckoutPresenterDidFailWithError(error, checkoutData: nil)
            return
        }

        presentCheckout(
            clientToken: clientToken,
            from: viewController,
            primerSettings: primerSettings,
            completion: completion,
            onShippingAddressChange: onShippingAddressChange,
            onShippingOptionChange: onShippingOptionChange,
            onBeforePaymentCreate: onBeforePaymentCreate
        )
    }

}

// MARK: - Integration Helpers

@available(iOS 15.0, *)
extension PrimerCheckoutPresenter {

    @objc public static var isAvailable: Bool {
        true  // Since we're already in an @available(iOS 15.0, *) context
    }

    @objc public static var isPresenting: Bool {
        shared.isPresentingCheckout || shared.activeCheckoutController != nil
    }

    private func findPresentingViewController() -> UIViewController? {
        guard
            let windowScene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }),
            let rootViewController = windowScene.windows.first(where: { $0.isKeyWindow })?
                .rootViewController
        else {
            return nil
        }

        return findTopViewController(from: rootViewController)
    }

    private func findTopViewController(from viewController: UIViewController) -> UIViewController {
        if let presented = viewController.presentedViewController {
            return findTopViewController(from: presented)
        }

        if let navigation = viewController as? UINavigationController,
           let top = navigation.topViewController {
            return findTopViewController(from: top)
        }
        if let tab = viewController as? UITabBarController,
           let selected = tab.selectedViewController {
            return findTopViewController(from: selected)
        }

        return viewController
    }
}

// MARK: - Sheet Dismissal Observer

/// Lets the presenter refuse a swipe and forwards the dismissal to it. UIKit calls
/// `presentationControllerDidDismiss` only when the shopper dismisses the sheet, never for
/// programmatic `dismiss(animated:)`.
@available(iOS 15.0, *)
@MainActor
private final class SheetDismissalObserver: NSObject, UIAdaptivePresentationControllerDelegate {
    private let shouldDismiss: () -> Bool
    private let onDismiss: () -> Void

    init(shouldDismiss: @escaping () -> Bool, onDismiss: @escaping () -> Void) {
        self.shouldDismiss = shouldDismiss
        self.onDismiss = onDismiss
    }

    func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
        shouldDismiss()
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
        onDismiss()
    }
}
