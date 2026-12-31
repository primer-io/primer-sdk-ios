//
//  FormRedirectPaymentMethod.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
enum FormRedirectPaymentMethodHelper {

  @MainActor
  static func createScopeForPaymentMethodType(
    _ paymentMethodType: String,
    checkoutScope: DefaultCheckoutScope,
    presentationContext: PresentationContext,
    diContainer: any ContainerProtocol
  ) async throws -> any PrimerPaymentMethodScope {
    do {
      let processPaymentInteractor: ProcessFormRedirectPaymentInteractor = try await diContainer.resolve(
        ProcessFormRedirectPaymentInteractor.self
      )
      let validationService: ValidationService = try await diContainer.resolve(
        ValidationService.self
      )
      let analyticsInteractor = try? await diContainer.resolve(
        CheckoutComponentsAnalyticsInteractorProtocol.self
      )

      return DefaultFormRedirectScope(
        paymentMethodType: paymentMethodType,
        checkoutScope: checkoutScope,
        presentationContext: presentationContext,
        processPaymentInteractor: processPaymentInteractor,
        validationService: validationService,
        analyticsInteractor: analyticsInteractor
      )
    } catch let primerError as PrimerError {
      throw primerError
    } catch {
      PrimerLogging.shared.logger.error(
        message: "[FormRedirectPaymentMethod] Failed to resolve dependencies for \(paymentMethodType): \(error)"
      )
      throw PrimerError.invalidArchitecture(
        description: "Required form redirect payment dependencies could not be resolved",
        recoverSuggestion: "Ensure CheckoutComponents DI registration runs before presenting form redirect."
      )
    }
  }

  @MainActor
  static func createView(checkoutScope: any PrimerCheckoutScope) -> AnyView? {
    // FormRedirectContainerView uses @ObservedObject DefaultFormRedirectScope, so the metatype must
    // stay concrete; SwiftUI's ObservableObject requires a concrete class.
    checkoutScope.getPaymentMethodScope(DefaultFormRedirectScope.self)
      .map { scope in
        scope.screen.map { AnyView($0(scope)) }
          ?? AnyView(FormRedirectContainerView(scope: scope) { FormRedirectScreen(scope: scope, state: $0) })
      }
  }

  /// The payment runs on the processing route, so its pending screen shows there, as in the Drop-in.
  @MainActor
  static func createProcessingView(scope: DefaultFormRedirectScope) -> some View {
    FormRedirectContainerView(scope: scope) { _ in ProcessingScreen() }
  }
}

/// Shows the pending screen while the shopper approves in the method's app, and `content` otherwise.
@available(iOS 15.0, *)
private struct FormRedirectContainerView<Content: View>: View {

  @ObservedObject var scope: DefaultFormRedirectScope
  @State private var currentState = PrimerFormRedirectState()
  @ViewBuilder let content: (PrimerFormRedirectState) -> Content

  var body: some View {
    Group {
      switch currentState.status {
      case .awaitingExternalCompletion:
        FormRedirectPendingScreen(scope: scope, state: currentState)
      default:
        content(currentState)
      }
    }
    .task {
      for await state in scope.state {
        currentState = state
      }
    }
  }
}

@available(iOS 15.0, *)
struct BlikPaymentMethod: PaymentMethodProtocol {

  static let paymentMethodType: String = PrimerPaymentMethodType.adyenBlik.rawValue

  @MainActor
  static func createScope(
    checkoutScope: PrimerCheckoutScope,
    diContainer: any ContainerProtocol
  ) async throws -> any PrimerPaymentMethodScope {
    let (scope, context) = try DefaultCheckoutScope.validated(from: checkoutScope)
    return try await FormRedirectPaymentMethodHelper.createScopeForPaymentMethodType(
      paymentMethodType,
      checkoutScope: scope,
      presentationContext: context,
      diContainer: diContainer
    )
  }

  @MainActor
  static func createView(checkoutScope: any PrimerCheckoutScope) -> AnyView? {
    FormRedirectPaymentMethodHelper.createView(checkoutScope: checkoutScope)
  }

}

@available(iOS 15.0, *)
struct MBWayPaymentMethod: PaymentMethodProtocol {

  static let paymentMethodType: String = PrimerPaymentMethodType.adyenMBWay.rawValue

  @MainActor
  static func createScope(
    checkoutScope: PrimerCheckoutScope,
    diContainer: any ContainerProtocol
  ) async throws -> any PrimerPaymentMethodScope {
    let (scope, context) = try DefaultCheckoutScope.validated(from: checkoutScope)
    return try await FormRedirectPaymentMethodHelper.createScopeForPaymentMethodType(
      paymentMethodType,
      checkoutScope: scope,
      presentationContext: context,
      diContainer: diContainer
    )
  }

  @MainActor
  static func createView(checkoutScope: any PrimerCheckoutScope) -> AnyView? {
    FormRedirectPaymentMethodHelper.createView(checkoutScope: checkoutScope)
  }

}

@available(iOS 15.0, *)
struct OvoPaymentMethod: PaymentMethodProtocol {

  static let paymentMethodType: String = PrimerPaymentMethodType.xenditOvo.rawValue

  @MainActor
  static func createScope(
    checkoutScope: PrimerCheckoutScope,
    diContainer: any ContainerProtocol
  ) async throws -> any PrimerPaymentMethodScope {
    let (scope, context) = try DefaultCheckoutScope.validated(from: checkoutScope)
    return try await FormRedirectPaymentMethodHelper.createScopeForPaymentMethodType(
      paymentMethodType,
      checkoutScope: scope,
      presentationContext: context,
      diContainer: diContainer
    )
  }

  @MainActor
  static func createView(checkoutScope: any PrimerCheckoutScope) -> AnyView? {
    FormRedirectPaymentMethodHelper.createView(checkoutScope: checkoutScope)
  }

}

@available(iOS 15.0, *)
enum FormRedirectPaymentMethod {

  @MainActor
  static func register() {
    PaymentMethodRegistry.shared.register(
      forKey: BlikPaymentMethod.paymentMethodType,
      scopeCreator: BlikPaymentMethod.createScope,
      viewCreator: BlikPaymentMethod.createView
    )
    PaymentMethodRegistry.shared.register(
      forKey: MBWayPaymentMethod.paymentMethodType,
      scopeCreator: MBWayPaymentMethod.createScope,
      viewCreator: MBWayPaymentMethod.createView
    )
    PaymentMethodRegistry.shared.register(
      forKey: OvoPaymentMethod.paymentMethodType,
      scopeCreator: OvoPaymentMethod.createScope,
      viewCreator: OvoPaymentMethod.createView
    )
  }
}
