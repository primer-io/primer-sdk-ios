//
//  DefaultCardFormScope.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerCore
@_spi(PrimerInternal) import PrimerFoundation
import SwiftUI

@available(iOS 15.0, *)
@MainActor
final class DefaultCardFormScope: CardFormFieldScopeInternal, ObservableObject, LogReporter {

  private(set) var presentationContext: PresentationContext = .fromPaymentSelection
  /// `PAYMENT_CARD`, or Bancontact, which pays through the same form without a CVV.
  let paymentMethodType: String

  var cardFormUIOptions: PrimerCardFormUIOptions? {
    checkoutScope?.cardFormUIOptions
  }

  var dismissalMechanism: [DismissalMechanism] {
    checkoutScope?.dismissalMechanism ?? []
  }

  var state: AsyncStream<PrimerCardFormState> {
    AsyncStream { continuation in
      let task = Task { [self] in
        for await _ in $structuredState.values {
          continuation.yield(structuredState.redactedForMerchant())
        }
        continuation.finish()
      }

      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }

  @Published var structuredState = PrimerCardFormState()
  var fieldValidationStates = FieldValidationStates()
  var waitForNetworkSelection: () async -> Void = {
    try? await Task.sleep(nanoseconds: PrimerHeadlessUniversalCheckout.RawDataManager.networkSelectionDebounce)
  }

  var currentState: PrimerCardFormState { structuredState.redactedForMerchant() }

  private weak var checkoutScope: DefaultCheckoutScope?
  private let processCardPaymentInteractor: ProcessCardPaymentInteractor
  private let validateInputInteractor: ValidateInputInteractor?
  private let cardNetworkDetectionInteractor: CardNetworkDetectionInteractor?
  private let analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol?
  private let configurationService: ConfigurationService
  private var billingAddressSent = false
  private var networkDetectionTask: Task<Void, Never>?
  private var binDataTask: Task<Void, Never>?
  private var networkSelectionTask: Task<Void, Never>?
  private var preferredNetwork: CardNetwork?
  private var lastSentNetwork: CardNetwork?
  /// The network the user explicitly picked from the co-badge selector. Auto-detection (keystroke
  /// and BIN stream) must not overwrite it while it remains in `availableNetworks`.
  private var userSelectedNetwork: CardNetwork?
  private var currentCardData: PrimerCardData?
  /// Set by `cancel()`, so a late BIN lookup does not select the card while the shopper pays with another method.
  private var hasLeft = false
  private var hasTrackedSelection = false
  private var hasTrackedDetailsEntered = false
  private var isCard: Bool { paymentMethodType == PrimerPaymentMethodType.paymentCard.rawValue }
  // As in Drop-in, only card payments check the networks; Bancontact cards read as Maestro.
  var allowedCardNetworks: [CardNetwork]? { isCard ? nil : [] }

  init(
    checkoutScope: DefaultCheckoutScope,
    presentationContext: PresentationContext = .fromPaymentSelection,
    paymentMethodType: String = PrimerPaymentMethodType.paymentCard.rawValue,
    processCardPaymentInteractor: ProcessCardPaymentInteractor,
    validateInputInteractor: ValidateInputInteractor? = nil,
    cardNetworkDetectionInteractor: CardNetworkDetectionInteractor? = nil,
    analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol? = nil,
    configurationService: ConfigurationService
  ) {
    self.checkoutScope = checkoutScope
    self.presentationContext = presentationContext
    self.paymentMethodType = paymentMethodType
    self.processCardPaymentInteractor = processCardPaymentInteractor
    self.validateInputInteractor = validateInputInteractor
    self.cardNetworkDetectionInteractor = cardNetworkDetectionInteractor
    self.analyticsInteractor = analyticsInteractor
    self.configurationService = configurationService

    // Lives on the state, not in a private copy: it is the same value the merchant reads from
    // `PrimerCardFormState.configuration` to learn which fields this session requires.
    let billingFields = buildBillingAddressFields()
    structuredState.configuration = CardFormConfiguration(
      // The Bancontact tokenization takes no CVV and always needs the name.
      cardFields: isCard
        ? [.cardNumber, .expiryDate, .cvv] + (configurationService.isCardholderNameEnabled ? [.cardholderName] : [])
        : [.cardNumber, .expiryDate, .cardholderName],
      billingFields: billingFields,
      requiresBillingAddress: !billingFields.isEmpty
    )
    // Network surcharges are card options, so another method shows its own, as its list row does.
    if !isCard { showSurcharge(checkoutScope.availablePaymentMethods.first { $0.type == paymentMethodType }?.surcharge) }

    if cardNetworkDetectionInteractor != nil {
      setupNetworkDetectionStream()
      setupBinDataStream()
    }
  }

  // The tasks wait on streams the repository owns and hold that repository, so only cancelling frees it.
  deinit {
    networkDetectionTask?.cancel()
    binDataTask?.cancel()
  }

  func getCardNetworkForCvv() -> CardNetwork {
    if let selectedNetwork = structuredState.selectedNetwork {
      selectedNetwork.network
    } else {
      CardNetwork(cardNumber: structuredState.data[.cardNumber])
    }
  }

  func updateFieldValidationState() {
    updateValidationState(
      cardNumber: fieldValidationStates.cardNumber,
      cvv: fieldValidationStates.cvv,
      expiry: fieldValidationStates.expiry,
      cardholderName: fieldValidationStates.cardholderName
    )
  }

  private func setupNetworkDetectionStream() {
    guard let interactor = cardNetworkDetectionInteractor else { return }

    networkDetectionTask = Task { [weak self] in
      for await networks in interactor.networkDetectionStream {
        guard let self else { return }
        structuredState.availableNetworks = networks.map { PrimerCardNetwork(network: $0) }

        // Drop a manual selection the latest detection no longer offers (card number changed).
        if let userSelectedNetwork, !networks.contains(userSelectedNetwork) {
          self.userSelectedNetwork = nil
        }

        // Keep the user's pinned network when it is still available; otherwise default to the first.
        if let effective = userSelectedNetwork ?? networks.first {
          structuredState.selectedNetwork = PrimerCardNetwork(network: effective)
          preferredNetwork = effective
          // Show the surcharge for the network actually dispatched (the user's pin, or the
          // auto-defaulted first network), so the displayed amount matches what the backend charges.
          // Only a pin, while it is the network shown, goes out as the preferred network (prepareCardPaymentData).
          updateSurchargeAmount(for: effective)
          if !structuredState.isLoading, !hasLeft {
            handleNetworkSelection(effective.rawValue)
          }
        } else {
          networkSelectionTask?.cancel()
          structuredState.selectedNetwork = nil
          preferredNetwork = nil
          userSelectedNetwork = nil
          updateSurchargeAmount(for: nil)
        }
      }
    }
  }

  private func setupBinDataStream() {
    guard let cardNetworkDetectionInteractor else { return }

    binDataTask = Task { [weak self] in
      for await binData in cardNetworkDetectionInteractor.binDataStream {
        guard let self else { return }
        structuredState.binData = binData
      }
    }
  }

  func updateField(_ fieldType: PrimerInputElementType, value: String) {
    switch fieldType {
    case .cardNumber:
      updateCardNumber(value)
    case .cvv:
      updateCvv(value)
    case .expiryDate:
      updateExpiryDate(value)
    case .cardholderName:
      updateCardholderName(value)
    case .postalCode:
      updatePostalCode(value)
    case .countryCode:
      updateCountryCode(value)
    case .city:
      updateCity(value)
    case .state:
      updateState(value)
    case .addressLine1:
      updateAddressLine1(value)
    case .addressLine2:
      updateAddressLine2(value)
    case .firstName:
      updateFirstName(value)
    case .lastName:
      updateLastName(value)
    case .email:
      updateEmail(value)
    case .retailer:
      updateRetailOutlet(value)
    case .otp:
      updateOtpCode(value)
    default:
      break
    }
  }

  func updateCardNumber(_ cardNumber: String) {
    // Keystrokes arrive digits-only, but a programmatic write may carry grouping spaces. Store
    // digits so masking, network detection and the field formatter all see one shape.
    let digits = cardNumber.filter(\.isWholeNumber)
    hasLeft = false
    // A pick belongs to the card it was made for, even when the next card offers the same network.
    if !digits.hasPrefix(structuredState.data[.cardNumber].prefix(8)) { userSelectedNetwork = nil }
    structuredState.data[.cardNumber] = digits
    updateCardData()

    Task {
      await triggerNetworkDetection(for: digits)
    }
  }

  private func triggerNetworkDetection(for cardNumber: String) async {
    guard let interactor = cardNetworkDetectionInteractor else { return }
    await interactor.detectNetworks(for: cardNumber)
  }

  func updateCvv(_ cvv: String) {
    structuredState.data[.cvv] = cvv.filter(\.isWholeNumber)
    updateCardData()
  }

  func updateExpiryDate(_ expiryDate: String) {
    structuredState.data[.expiryDate] = expiryDate
    updateCardData()
  }

  func updateExpiryMonth(_ month: String) {
    let currentExpiry = structuredState.data[.expiryDate]
    let components = currentExpiry.components(separatedBy: "/")
    let year = components.count >= 2 ? components[1] : ""
    structuredState.data[.expiryDate] = "\(month)/\(year)"
    updateCardData()
  }

  func updateExpiryYear(_ year: String) {
    let currentExpiry = structuredState.data[.expiryDate]
    let components = currentExpiry.components(separatedBy: "/")
    let month = components.count >= 1 ? components[0] : ""
    structuredState.data[.expiryDate] = "\(month)/\(year)"
    updateCardData()
  }

  func updateCardholderName(_ name: String) {
    structuredState.data[.cardholderName] = name
    updateCardData()
  }

  func updateFirstName(_ firstName: String) {
    updateBillingField(.firstName, firstName)
  }

  func updateLastName(_ lastName: String) {
    updateBillingField(.lastName, lastName)
  }

  func updateEmail(_ email: String) {
    structuredState.data[.email] = email
  }

  func updateAddressLine1(_ addressLine1: String) {
    updateBillingField(.addressLine1, addressLine1)
  }

  func updateAddressLine2(_ addressLine2: String) {
    updateBillingField(.addressLine2, addressLine2)
  }

  func updateCity(_ city: String) {
    updateBillingField(.city, city)
  }

  func updateState(_ state: String) {
    updateBillingField(.state, state)
  }

  func updatePostalCode(_ postalCode: String) {
    updateBillingField(.postalCode, postalCode)
  }

  func updateCountryCode(_ countryCode: String) {
    updateBillingField(.countryCode, countryCode)

    if let code = CountryCode(rawValue: countryCode.uppercased()),
       let country = DefaultSelectCountryScope.convertCountryCodeToPrimerCountry(code) {
      structuredState.selectedCountry = country
    }
  }

  func updateOtpCode(_ otpCode: String) {
    structuredState.data[.otp] = otpCode
  }

  /// Manual selection from the co-badge selector — pins the network so auto-detection won't override it.
  func updateSelectedCardNetwork(_ network: String) {
    applySelectedNetwork(network, userInitiated: true)
  }

  /// Auto-detection (keystroke / BIN prefix) — applies only when the user hasn't pinned a still-available network.
  func autoSelectDetectedNetwork(_ network: String) {
    guard pinnedNetworkIfStillAvailable == nil else { return }
    applySelectedNetwork(network, userInitiated: false)
  }

  /// The user's pinned network, but only while it remains in `availableNetworks`.
  private var pinnedNetworkIfStillAvailable: CardNetwork? {
    guard let userSelectedNetwork,
      structuredState.availableNetworks.contains(where: { $0.network == userSelectedNetwork })
    else { return nil }
    return userSelectedNetwork
  }

  private func applySelectedNetwork(_ network: String, userInitiated: Bool) {
    if let cardNetwork = CardNetwork(rawValue: network) {
      if cardNetwork == .unknown {
        structuredState.selectedNetwork = nil
        preferredNetwork = nil
        if userInitiated { userSelectedNetwork = nil }
        updateSurchargeAmount(for: nil)
      } else {
        structuredState.selectedNetwork = PrimerCardNetwork(network: cardNetwork)
        preferredNetwork = cardNetwork
        if userInitiated { userSelectedNetwork = cardNetwork }
        updateSurchargeAmount(for: cardNetwork)
      }
    }

    updateCardData()
    handleNetworkSelection(network)
  }

  private func handleNetworkSelection(_ networkString: String) {
    guard let interactor = cardNetworkDetectionInteractor,
      let cardNetwork = CardNetwork(rawValue: networkString)
    else { return }
    networkSelectionTask?.cancel()
    guard cardNetwork != lastSentNetwork else { return }
    networkSelectionTask = Task { [weak self, waitForNetworkSelection] in
      await waitForNetworkSelection()
      guard let self, !Task.isCancelled else { return }
      lastSentNetwork = cardNetwork
      await interactor.selectNetwork(cardNetwork)
    }
  }

  func updateRetailOutlet(_ retailOutlet: String) {
    structuredState.data[.retailer] = retailOutlet
  }

  func start() { hasLeft = false }

  func submit() {
    Task { [self] in
      await performSubmit()
    }
  }

  // A running payment cannot be stopped, so leaving the form would only hide it, as in the Drop-in.
  func onBack() {
    if presentationContext.shouldShowBackButton, !structuredState.isLoading {
      lastSentNetwork = nil
      networkSelectionTask?.cancel()
      checkoutScope?.checkoutNavigator.navigateBack()
    }
  }

  // Detection keeps running: an inline form stays on the page, and picking Card again reuses this scope.
  func cancel() {
    guard !structuredState.isLoading else { return }
    hasLeft = true
    networkSelectionTask?.cancel()
    checkoutScope?.cancelActivePaymentMethod(returnToSelection: presentationContext.shouldShowBackButton)
  }

  lazy var selectCountry: PrimerSelectCountryScope = DefaultSelectCountryScope(cardFormScope: self)

  private func updateCardData() {
    let cardData = PrimerCardData(
      cardNumber: structuredState.data[.cardNumber].replacingOccurrences(of: " ", with: ""),
      expiryDate: structuredState.data[.expiryDate],
      cvv: structuredState.data[.cvv],
      cardholderName: structuredState.data[.cardholderName].isEmpty
        ? nil : structuredState.data[.cardholderName]
    )

    if let preferredNetwork {
      cardData.cardNetwork = preferredNetwork
    }

    currentCardData = cardData
  }

  private func createBillingAddress() -> ClientSession.Address? {
    guard !structuredState.data[.postalCode].isEmpty else { return nil }

    return ClientSession.Address(
      firstName: structuredState.data[.firstName].isEmpty ? nil : structuredState.data[.firstName],
      lastName: structuredState.data[.lastName].isEmpty ? nil : structuredState.data[.lastName],
      addressLine1: structuredState.data[.addressLine1].isEmpty
        ? nil : structuredState.data[.addressLine1],
      addressLine2: structuredState.data[.addressLine2].isEmpty
        ? nil : structuredState.data[.addressLine2],
      city: structuredState.data[.city].isEmpty ? nil : structuredState.data[.city],
      postalCode: structuredState.data[.postalCode],
      state: structuredState.data[.state].isEmpty ? nil : structuredState.data[.state],
      countryCode: structuredState.data[.countryCode].isEmpty
        ? nil : CountryCode(rawValue: structuredState.data[.countryCode])
    )
  }

  func performSubmit() async {
    // Checked and set before any await, so a second tap or retry cannot start another payment.
    guard !structuredState.isLoading else { return }
    structuredState.isLoading = true
    networkSelectionTask?.cancel()
    lastSentNetwork = nil

    // A merchant's own button can submit an invalid form, which is not the shopper doing their part.
    let isShopperSubmit = structuredState.isValid
    if isShopperSubmit { hasTrackedDetailsEntered = true }

    do {
      // The merchant gate runs before any navigation: `startProcessing()` presents the processing
      // screen, and UIKit drops merchant UI raised from the callback while that transition is live.
      try await checkoutScope?.invokeBeforePaymentCreate(paymentMethodType: paymentMethodType)

      checkoutScope?.startProcessing(payingWith: self)
      // Before the address upload, so a failed upload still counts as a submitted payment.
      await analyticsInteractor?.trackProcessingStarted(paymentMethodType)
      if isShopperSubmit { await analyticsInteractor?.trackSubmitted(paymentMethodType) }

      try await sendBillingAddressIfNeeded()
      let cardData = try await prepareCardPaymentData()
      let result = try await processCardPayment(cardData: cardData)
      await handlePaymentSuccess(result)
    } catch {
      await handlePaymentError(error)
    }
  }

  private func sendBillingAddressIfNeeded() async throws {
    guard !billingAddressSent, let billingAddress = createBillingAddress() else { return }
    try await ClientSessionActionsModule
      .updateBillingAddressViaClientSessionActionWithAddressIfNeeded(billingAddress)
    billingAddressSent = true
  }

  private func prepareCardPaymentData() async throws -> CardPaymentData {
    let (expiryMonth, fullYear) = try parseExpiryComponents()

    return CardPaymentData(
      cardNumber: structuredState.data[.cardNumber].replacingOccurrences(of: " ", with: ""),
      cvv: structuredState.data[.cvv],
      expiryMonth: expiryMonth,
      expiryYear: fullYear,
      cardholderName: structuredState.data[.cardholderName],
      selectedNetwork: userSelectedNetwork == preferredNetwork ? userSelectedNetwork : nil,
      surchargeNetwork: preferredNetwork,
      paymentMethodType: paymentMethodType
    )
  }

  private func parseExpiryComponents() throws -> (month: String, year: String) {
    let expiryComponents = structuredState.data[.expiryDate].components(separatedBy: "/")
    guard expiryComponents.count == 2 else {
      throw PrimerError.invalidValue(
        key: "expiryDate",
        value: structuredState.data[.expiryDate],
        reason: "Invalid expiry date format. Expected MM/YY or MM/YYYY"
      )
    }

    let expiryMonth = expiryComponents[0]
    let expiryYear = expiryComponents[1]
    let fullYear = expiryYear.count == 2 ? "20\(expiryYear)" : expiryYear

    return (expiryMonth, fullYear)
  }

  private func processCardPayment(cardData: CardPaymentData) async throws -> PaymentResult {
    // A checkout that went away during the merchant gate starts no payment, as in the Drop-in.
    guard checkoutScope != nil else { throw PrimerError.cancelled(paymentMethodType: paymentMethodType) }
    return try await processCardPaymentInteractor.execute(cardData: cardData)
  }

  private func handlePaymentError(_ error: Error) async {
    structuredState.isLoading = false
    billingAddressSent = false
    let failure = PaymentFailure(unwrapping: error)
    checkoutScope?.handlePaymentError(failure.error, checkoutData: failure.checkoutData)
  }

  private func handlePaymentSuccess(_ result: PaymentResult) async {
    structuredState.isLoading = false
    checkoutScope?.handlePaymentSuccess(result)
  }

  private func updateSurchargeAmount(for network: CardNetwork?) {
    guard isCard else { return }
    showSurcharge(network?.surcharge)
  }

  private func showSurcharge(_ surcharge: Int?) {
    guard let surcharge, surcharge > 0,
      configurationService.apiConfiguration?.clientSession?.order?.merchantAmount == nil,
      let currency = configurationService.currency
    else {
      structuredState.surchargeAmountRaw = nil
      structuredState.surchargeAmount = nil
      return
    }

    let formattedSurcharge =
      "+ \(surcharge.toCurrencyString(currency: currency, locale: configurationService.locale))"
    structuredState.surchargeAmountRaw = surcharge
    structuredState.surchargeAmount = formattedSurcharge
  }

  func updateValidationState(cardNumber: Bool, cvv: Bool, expiry: Bool, cardholderName: Bool) {
    let hasValidCardNumber =
      cardNumber
      && !structuredState.data[.cardNumber].replacingOccurrences(of: " ", with: "").isEmpty
    let hasValidCvv = !structuredState.configuration.cardFields.contains(.cvv)
      || cvv && !structuredState.data[.cvv].isEmpty
    let hasValidExpiry = expiry && !structuredState.data[.expiryDate].isEmpty
    let hasValidCardholderName = !structuredState.configuration.cardFields.contains(.cardholderName)
      || cardholderName && !structuredState.data[.cardholderName].isEmpty

    structuredState.isValid =
      hasValidCardNumber && hasValidCvv && hasValidExpiry && hasValidCardholderName && hasValidBillingAddress

    if structuredState.isValid {
      structuredState.fieldErrors.removeAll()
    }

    trackCardEntryProgress()
  }

  /// SELECTION on the first input (a standalone form has no list tap), DETAILS_ENTERED once every field is filled.
  private func trackCardEntryProgress() {
    let fields = structuredState.configuration.cardFields
    let selects = !hasTrackedSelection && fields.contains { !structuredState.data[$0].isEmpty }
    let entersDetails = !hasTrackedDetailsEntered && fields.allSatisfy { !structuredState.data[$0].isEmpty }
    guard selects || entersDetails else { return }
    hasTrackedSelection = hasTrackedSelection || selects
    hasTrackedDetailsEntered = hasTrackedDetailsEntered || entersDetails

    Task { [self] in
      if selects { await analyticsInteractor?.trackMethodSelected(paymentMethodType) }
      if entersDetails { await analyticsInteractor?.trackDetailsEntered(paymentMethodType) }
    }
  }

  func getFieldValue(_ fieldType: PrimerInputElementType) -> String {
    switch fieldType {
    case .cardNumber: PrimerCardFormState.maskedPAN(structuredState.data[.cardNumber])
    case .cvv: ""
    default: structuredState.data[fieldType]
    }
  }

  func fieldDisplayValue(_ fieldType: PrimerInputElementType) -> String {
    structuredState.data[fieldType]
  }

  func formattedPayAmount(surchargeAmount: Int?) -> String? {
    configurationService.formattedOrderAmount(surcharge: surchargeAmount)
  }

  func setFieldError(
    _ fieldType: PrimerInputElementType, message: String, errorCode: String? = nil
  ) {
    structuredState.setError(message, for: fieldType, errorCode: errorCode)
    announceFieldErrors()
  }

  func clearFieldError(_ fieldType: PrimerInputElementType) {
    structuredState.clearError(for: fieldType)
  }

  func getFieldError(_ fieldType: PrimerInputElementType) -> String? {
    structuredState.errorMessage(for: fieldType)
  }

  func getFormConfiguration() -> CardFormConfiguration {
    structuredState.configuration
  }

  private func buildBillingAddressFields() -> [PrimerInputElementType] {
    guard let options = configurationService.billingAddressOptions,
      options.postalCode == true
    else {
      return []
    }

    var fields: [PrimerInputElementType] = []

    if options.countryCode == true { fields.append(.countryCode) }
    if options.firstName == true { fields.append(.firstName) }
    if options.lastName == true { fields.append(.lastName) }
    if options.addressLine1 == true { fields.append(.addressLine1) }
    if options.addressLine2 == true { fields.append(.addressLine2) }
    fields.append(.postalCode)
    if options.city == true { fields.append(.city) }
    if options.state == true { fields.append(.state) }

    return fields
  }

  private func announceFieldErrors() {
    guard let container = DIContainer.currentSync,
      let announcementService = try? container.resolveSync(AccessibilityAnnouncementService.self)
    else {
      return
    }

    let errorCount = structuredState.fieldErrors.count

    guard errorCount > 0 else { return }

    if errorCount == 1 {
      // Single error - announce the error message directly
      if let firstError = structuredState.fieldErrors.first {
        announcementService.announceError(firstError.message)
      }
    } else {
      // Multiple errors - announce count first, then first error details
      let countMessage = CheckoutComponentsStrings.a11yMultipleErrors(errorCount)
      let firstErrorMessage = structuredState.fieldErrors.first?.message ?? ""
      let combinedMessage = "\(countMessage). \(firstErrorMessage)"
      announcementService.announceError(combinedMessage)
    }
  }

}
