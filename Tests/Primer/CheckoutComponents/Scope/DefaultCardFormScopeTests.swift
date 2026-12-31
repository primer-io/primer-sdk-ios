//
//  DefaultCardFormScopeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

// MARK: - DefaultCardFormScope Tests

@available(iOS 15.0, *)
@MainActor
final class DefaultCardFormScopeTests: XCTestCase {

    // MARK: - Test Helpers

    private func createTestContainer() async throws -> Container {
        try await ContainerTestHelpers.createTestContainer()
    }

    private func createCardFormScope(
        checkoutScope: DefaultCheckoutScope,
        processCardPaymentInteractor: ProcessCardPaymentInteractor? = nil,
        validateInputInteractor: ValidateInputInteractor? = nil,
        cardNetworkDetectionInteractor: CardNetworkDetectionInteractor? = nil,
        configurationService: ConfigurationService? = nil,
        analyticsInteractor: CheckoutComponentsAnalyticsInteractorProtocol = MockAnalyticsInteractor(),
        waitForNetworkSelection: @escaping () async -> Void = {}
    ) -> DefaultCardFormScope {
        let scope = DefaultCardFormScope(
            checkoutScope: checkoutScope,
            presentationContext: .fromPaymentSelection,
            processCardPaymentInteractor: processCardPaymentInteractor ?? MockProcessCardPaymentInteractor(),
            validateInputInteractor: validateInputInteractor ?? MockValidateInputInteractor(),
            cardNetworkDetectionInteractor: cardNetworkDetectionInteractor ?? MockCardNetworkDetectionInteractor(),
            analyticsInteractor: analyticsInteractor,
            configurationService: configurationService ?? MockConfigurationService.withDefaultConfiguration()
        )
        scope.waitForNetworkSelection = waitForNetworkSelection
        return scope
    }

    // MARK: - currentState Tests

    func test_currentState_isRedactedForMerchant() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateCardNumber(TestData.CardNumbers.validVisa)
            scope.updateCvv("123")

            // currentState is the merchant-facing view: PCI fields are masked...
            XCTAssertEqual(
                scope.currentState.data[.cardNumber],
                PrimerCardFormState.maskedPAN(TestData.CardNumbers.validVisa)
            )
            XCTAssertEqual(scope.currentState.data[.cvv], "")
            // ...while structuredState keeps the raw values for tokenisation.
            XCTAssertEqual(scope.structuredState.data[.cardNumber], TestData.CardNumbers.validVisa)
            XCTAssertEqual(scope.structuredState.data[.cvv], "123")
        }
    }

    func test_stateStream_yieldsRedactedPCIFields() async throws {
        let container = try await createTestContainer()

        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateCardNumber(TestData.CardNumbers.validVisa)
            scope.updateCvv("123")

            // The merchant-observable AsyncStream must never carry raw PAN/CVV.
            let state = try await awaitFirst(scope.state)
            XCTAssertEqual(
                state.data[.cardNumber],
                PrimerCardFormState.maskedPAN(TestData.CardNumbers.validVisa)
            )
            XCTAssertEqual(state.data[.cvv], "")
        }
    }

    // MARK: - Card Number Field Validation Tests

    func test_cardNumberField_validatesCorrectly() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mockValidator = MockValidateInputInteractor()
            mockValidator.setValidResult(for: .cardNumber)

            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                validateInputInteractor: mockValidator
            )

            scope.updateCardNumber(TestData.CardNumbers.validVisa)

            // The raw value is stored internally for tokenisation...
            XCTAssertEqual(scope.structuredState.data[.cardNumber], TestData.CardNumbers.validVisa)
            // ...but the merchant-facing getter returns it masked.
            XCTAssertEqual(
                scope.getFieldValue(.cardNumber),
                PrimerCardFormState.maskedPAN(TestData.CardNumbers.validVisa)
            )
        }
    }

    // MARK: - CVV Field Validation Tests

    func test_cvvField_validatesForCardNetwork() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mockValidator = MockValidateInputInteractor()

            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                validateInputInteractor: mockValidator
            )

            scope.updateCvv("123")
            XCTAssertEqual(scope.structuredState.data[.cvv], "123")
            // CVV is never surfaced through the merchant-facing getter.
            XCTAssertEqual(scope.getFieldValue(.cvv), "")

            scope.updateCvv("1234")
            XCTAssertEqual(scope.structuredState.data[.cvv], "1234")
            XCTAssertEqual(scope.getFieldValue(.cvv), "")
        }
    }

    // MARK: - Expiry Field Validation Tests

    func test_expiryField_acceptsValidDate() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mockValidator = MockValidateInputInteractor()
            mockValidator.setValidResult(for: .expiryDate)

            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                validateInputInteractor: mockValidator
            )

            scope.updateExpiryDate("12/30")

            let expiryDate = scope.getFieldValue(.expiryDate)
            XCTAssertEqual(expiryDate, "12/30")

            let error = scope.getFieldError(.expiryDate)
            XCTAssertNil(error)
        }
    }

    // MARK: - Cardholder Name Validation Tests

    func test_cardholderNameField_validatesCorrectly() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mockValidator = MockValidateInputInteractor()
            mockValidator.setValidResult(for: .cardholderName)

            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                validateInputInteractor: mockValidator
            )

            scope.updateCardholderName("John Doe")

            let name = scope.getFieldValue(.cardholderName)
            XCTAssertEqual(name, "John Doe")
        }
    }

    // MARK: - State Reflects Field Validation Tests

    func test_state_reflectsFieldValidation() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mockValidator = MockValidateInputInteractor()

            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                validateInputInteractor: mockValidator
            )

            XCTAssertTrue(scope.structuredState.fieldErrors.isEmpty)

            scope.setFieldError(.cardNumber, message: "Invalid card", errorCode: "INVALID")
            XCTAssertFalse(scope.structuredState.fieldErrors.isEmpty)

            scope.clearFieldError(.cardNumber)
            XCTAssertTrue(scope.structuredState.fieldErrors.isEmpty)
        }
    }

    // MARK: - Submit Tests

    func test_submit_withValidData_triggersPayment() async throws {
        let container = try await createTestContainer()

        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mockPaymentInteractor = MockProcessCardPaymentInteractor()
            let mockValidator = MockValidateInputInteractor()

            mockValidator.setValidResult(for: .cardNumber)
            mockValidator.setValidResult(for: .cvv)
            mockValidator.setValidResult(for: .expiryDate)
            mockValidator.setValidResult(for: .cardholderName)

            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                processCardPaymentInteractor: mockPaymentInteractor,
                validateInputInteractor: mockValidator
            )

            scope.updateCardNumber(TestData.CardNumbers.validVisa)
            scope.updateCvv("123")
            scope.updateExpiryDate("12/30")
            scope.updateCardholderName("John Doe")

            scope.updateValidationState(
                cardNumber: true,
                cvv: true,
                expiry: true,
                cardholderName: true
            )

            await scope.performSubmit()

            XCTAssertEqual(mockPaymentInteractor.executeCallCount, 1)
            let cardData = try XCTUnwrap(mockPaymentInteractor.lastCardData)
            XCTAssertEqual(cardData.cardNumber, TestData.CardNumbers.validVisa)
            XCTAssertEqual(cardData.cvv, "123")
            XCTAssertEqual(cardData.expiryMonth, "12")
            XCTAssertEqual(cardData.expiryYear, "2030")
            XCTAssertEqual(cardData.cardholderName, "John Doe")
        }
    }

    // MARK: - Network sent at payment (only the shopper's pick)

    func test_submit_coBadgedDefault_sendsNoNetwork() async throws {
        let cardData = try await submitCoBadgedCard(picks: [])
        XCTAssertNil(cardData.selectedNetwork)
        XCTAssertEqual(cardData.surchargeNetwork, .cartesBancaires)
    }

    func test_submit_afterPick_sendsPickedNetwork() async throws {
        let cardData = try await submitCoBadgedCard(picks: [.visa])
        XCTAssertEqual(cardData.selectedNetwork, .visa)
        XCTAssertEqual(cardData.surchargeNetwork, .visa)
    }

    func test_submit_afterPickingDefaultBack_sendsIt() async throws {
        let cardData = try await submitCoBadgedCard(picks: [.visa, .cartesBancaires])
        XCTAssertEqual(cardData.selectedNetwork, .cartesBancaires)
        XCTAssertEqual(cardData.surchargeNetwork, .cartesBancaires)
    }

    func test_submit_pickNoLongerShown_sendsNoNetwork() async throws {
        let container = try await createTestContainer()
        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mockPaymentInteractor = MockProcessCardPaymentInteractor()
            let scope = createCardFormScope(checkoutScope: checkoutScope, processCardPaymentInteractor: mockPaymentInteractor)

            // A pick made before detection, then the keystroke guess shows another network
            scope.updateSelectedCardNetwork(CardNetwork.visa.rawValue)
            scope.updateCardNumber(TestData.CardNumbers.validMastercard)
            scope.autoSelectDetectedNetwork(CardNetwork.masterCard.rawValue)
            scope.updateExpiryDate("12/30")
            await scope.performSubmit()

            let cardData = try XCTUnwrap(mockPaymentInteractor.lastCardData)
            XCTAssertNil(cardData.selectedNetwork)
            XCTAssertEqual(cardData.surchargeNetwork, .masterCard)
        }
    }

    /// Detects Cartes Bancaires + Visa, Cartes Bancaires shown by default after a keystroke guess of Visa,
    /// applies the shopper's picks, then pays.
    private func submitCoBadgedCard(picks: [CardNetwork]) async throws -> CardPaymentData {
        let container = try await createTestContainer()
        return try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mockPaymentInteractor = MockProcessCardPaymentInteractor()
            let mockDetection = MockCardNetworkDetectionInteractor()
            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                processCardPaymentInteractor: mockPaymentInteractor,
                cardNetworkDetectionInteractor: mockDetection
            )

            scope.updateCardNumber(TestData.CardNumbers.coBadgedCartesBancairesVisa)
            scope.autoSelectDetectedNetwork(CardNetwork.visa.rawValue)
            mockDetection.emitNetworks([.cartesBancaires, .visa])
            try await withTimeout(2.0) {
                while scope.structuredState.availableNetworks.count < 2 { await Task.yield() }
            }
            XCTAssertEqual(scope.structuredState.selectedNetwork?.network, .cartesBancaires)
            for pick in picks {
                scope.updateSelectedCardNetwork(pick.rawValue)
            }

            scope.updateExpiryDate("12/30")
            await scope.performSubmit()

            return try XCTUnwrap(mockPaymentInteractor.lastCardData)
        }
    }

    func test_onSubmit_callsSubmit() async throws {
        let container = try await createTestContainer()

        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mockPaymentInteractor = MockProcessCardPaymentInteractor()
            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                processCardPaymentInteractor: mockPaymentInteractor
            )

            scope.updateCardNumber(TestData.CardNumbers.validVisa)
            scope.updateCvv("123")
            scope.updateExpiryDate("12/30")
            scope.updateCardholderName("John Doe")

            await scope.performSubmit()

            XCTAssertEqual(mockPaymentInteractor.executeCallCount, 1)
            let cardData = try XCTUnwrap(mockPaymentInteractor.lastCardData)
            XCTAssertEqual(cardData.cardNumber, TestData.CardNumbers.validVisa)
            XCTAssertEqual(cardData.cvv, "123")
            XCTAssertEqual(cardData.expiryMonth, "12")
            XCTAssertEqual(cardData.expiryYear, "2030")
            XCTAssertEqual(cardData.cardholderName, "John Doe")
        }
    }

    // MARK: - Co-Badged Card Detection Tests

    func test_coBadgedCardDetection_exposesNetworkOptions() async throws {
        let container = try await createTestContainer()

        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mockNetworkDetector = MockCardNetworkDetectionInteractor()

            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                cardNetworkDetectionInteractor: mockNetworkDetector
            )

            scope.updateCardNumber(TestData.CardNumbers.validVisa)

            try await withTimeout(2.0) {
                while mockNetworkDetector.detectNetworksCallCount < 1 { await Task.yield() }
            }

            XCTAssertEqual(mockNetworkDetector.detectNetworksCallCount, 1)
        }
    }

    // MARK: - Co-badged Network Selection (user pin)

    func test_manualSelection_survivesAutoDetectKeystroke() async throws {
        let container = try await createTestContainer()
        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mock = MockCardNetworkDetectionInteractor()
            let scope = createCardFormScope(checkoutScope: checkoutScope, cardNetworkDetectionInteractor: mock)

            mock.emitNetworks([.visa, .cartesBancaires])
            try await withTimeout(2.0) {
                while scope.structuredState.availableNetworks.count < 2 { await Task.yield() }
            }

            scope.updateSelectedCardNetwork(CardNetwork.cartesBancaires.rawValue)
            XCTAssertEqual(scope.structuredState.selectedNetwork?.network, .cartesBancaires)

            // A subsequent keystroke auto-detect must NOT overwrite the user's pinned network.
            scope.autoSelectDetectedNetwork(CardNetwork.visa.rawValue)
            XCTAssertEqual(scope.structuredState.selectedNetwork?.network, .cartesBancaires)
        }
    }

    func test_manualSelection_survivesBinReemission() async throws {
        let container = try await createTestContainer()
        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mock = MockCardNetworkDetectionInteractor()
            let scope = createCardFormScope(checkoutScope: checkoutScope, cardNetworkDetectionInteractor: mock)

            mock.emitNetworks([.visa, .cartesBancaires])
            try await withTimeout(2.0) {
                while scope.structuredState.availableNetworks.count < 2 { await Task.yield() }
            }
            scope.updateSelectedCardNetwork(CardNetwork.cartesBancaires.rawValue)

            // Re-emission still containing the pinned network must keep it (not revert to first).
            mock.emitNetworks([.cartesBancaires, .visa, .masterCard])
            try await withTimeout(2.0) {
                while scope.structuredState.availableNetworks.count != 3 { await Task.yield() }
            }
            XCTAssertEqual(scope.structuredState.selectedNetwork?.network, .cartesBancaires)
        }
    }

    func test_manualSelection_clearedWhenNetworkNoLongerAvailable() async throws {
        let container = try await createTestContainer()
        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mock = MockCardNetworkDetectionInteractor()
            let scope = createCardFormScope(checkoutScope: checkoutScope, cardNetworkDetectionInteractor: mock)

            mock.emitNetworks([.visa, .cartesBancaires])
            try await withTimeout(2.0) {
                while scope.structuredState.availableNetworks.count < 2 { await Task.yield() }
            }
            scope.updateSelectedCardNetwork(CardNetwork.cartesBancaires.rawValue)

            // The pinned network is no longer offered → pin clears, auto-detect resumes.
            mock.emitNetworks([.masterCard])
            try await withTimeout(2.0) {
                while scope.structuredState.availableNetworks.count != 1 { await Task.yield() }
            }
            XCTAssertEqual(scope.structuredState.selectedNetwork?.network, .masterCard)
        }
    }

    func test_clearingNetworks_resetsSelectionToAuto() async throws {
        let container = try await createTestContainer()
        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mock = MockCardNetworkDetectionInteractor()
            let scope = createCardFormScope(checkoutScope: checkoutScope, cardNetworkDetectionInteractor: mock)

            mock.emitNetworks([.visa, .cartesBancaires])
            try await withTimeout(2.0) {
                while scope.structuredState.availableNetworks.count < 2 { await Task.yield() }
            }
            scope.updateSelectedCardNetwork(CardNetwork.cartesBancaires.rawValue)

            mock.emitNetworks([])
            try await withTimeout(2.0) {
                while !scope.structuredState.availableNetworks.isEmpty { await Task.yield() }
            }
            XCTAssertNil(scope.structuredState.selectedNetwork)

            // Auto-detection resumes after the pin is gone.
            mock.emitNetworks([.visa])
            try await withTimeout(2.0) {
                while scope.structuredState.availableNetworks.count != 1 { await Task.yield() }
            }
            XCTAssertEqual(scope.structuredState.selectedNetwork?.network, .visa)
        }
    }

    func test_autoDetect_withoutManualSelection_followsFirstNetwork() async throws {
        let container = try await createTestContainer()
        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mock = MockCardNetworkDetectionInteractor()
            let scope = createCardFormScope(checkoutScope: checkoutScope, cardNetworkDetectionInteractor: mock)

            mock.emitNetworks([.visa, .cartesBancaires])
            try await withTimeout(2.0) {
                while scope.structuredState.availableNetworks.count < 2 { await Task.yield() }
            }
            XCTAssertEqual(scope.structuredState.selectedNetwork?.network, .visa)
        }
    }

    func test_lookupReturnsSentNetwork_sendsNothingNew() async throws {
        let container = try await createTestContainer()
        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mock = MockCardNetworkDetectionInteractor()
            let scope = createCardFormScope(checkoutScope: checkoutScope, cardNetworkDetectionInteractor: mock)

            scope.autoSelectDetectedNetwork(CardNetwork.visa.rawValue)
            try await withTimeout(2.0) {
                while mock.selectNetworkCallCount < 1 { await Task.yield() }
            }

            mock.emitNetworks([.visa])
            mock.emitNetworks([])
            mock.emitNetworks([.visa])
            mock.emitNetworks([.cartesBancaires, .visa])
            try await withTimeout(2.0) {
                while mock.lastSelectedNetwork != .cartesBancaires { await Task.yield() }
            }
            XCTAssertEqual(mock.selectNetworkCallCount, 2)
        }
    }

    func test_onBack_lookupReturnsSentNetwork_sendsItAgain() async throws {
        let container = try await createTestContainer()
        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mock = MockCardNetworkDetectionInteractor()
            let scope = createCardFormScope(checkoutScope: checkoutScope, cardNetworkDetectionInteractor: mock)

            mock.emitNetworks([.cartesBancaires, .visa])
            try await withTimeout(2.0) {
                while mock.selectNetworkCallCount < 1 { await Task.yield() }
            }

            scope.onBack()
            mock.emitNetworks([])
            mock.emitNetworks([.cartesBancaires, .visa])
            try await withTimeout(2.0) {
                while mock.selectNetworkCallCount < 2 { await Task.yield() }
            }
            XCTAssertEqual(mock.lastSelectedNetwork, .cartesBancaires)
        }
    }

    func test_lookupDuringPayment_showsNetworkAndSendsNothing() async throws {
        let container = try await createTestContainer()
        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mock = MockCardNetworkDetectionInteractor()
            let scope = createCardFormScope(checkoutScope: checkoutScope, cardNetworkDetectionInteractor: mock)

            scope.autoSelectDetectedNetwork(CardNetwork.visa.rawValue)
            try await withTimeout(2.0) {
                while mock.selectNetworkCallCount < 1 { await Task.yield() }
            }

            scope.structuredState.isLoading = true
            mock.emitNetworks([.cartesBancaires, .visa])
            try await withTimeout(2.0) {
                while scope.structuredState.selectedNetwork?.network != .cartesBancaires { await Task.yield() }
            }

            scope.structuredState.isLoading = false
            mock.emitNetworks([.masterCard])
            try await withTimeout(2.0) {
                while mock.lastSelectedNetwork != .masterCard { await Task.yield() }
            }
            XCTAssertEqual(mock.selectNetworkCallCount, 2)
        }
    }

    func test_singleNetwork_autoApplies() async throws {
        let container = try await createTestContainer()
        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mock = MockCardNetworkDetectionInteractor()
            let scope = createCardFormScope(checkoutScope: checkoutScope, cardNetworkDetectionInteractor: mock)

            mock.emitNetworks([.visa])
            try await withTimeout(2.0) {
                while scope.structuredState.availableNetworks.count != 1 { await Task.yield() }
            }
            XCTAssertEqual(scope.structuredState.selectedNetwork?.network, .visa)
        }
    }

    func test_networkChangesWhileTyping_sendOneSelectWithTheLastNetwork() async throws {
        let container = try await createTestContainer()
        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mock = MockCardNetworkDetectionInteractor()
            let gate = NetworkSelectionGate()
            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                cardNetworkDetectionInteractor: mock,
                waitForNetworkSelection: gate.wait
            )

            scope.autoSelectDetectedNetwork(CardNetwork.visa.rawValue)
            scope.autoSelectDetectedNetwork(CardNetwork.masterCard.rawValue)
            mock.emitNetworks([.cartesBancaires, .visa])
            try await releaseSelections(afterHolding: 3, on: gate)
            try await withTimeout(2.0) {
                while mock.selectNetworkCallCount < 1 { await Task.yield() }
            }

            XCTAssertEqual(mock.lastSelectedNetwork, .cartesBancaires)
            XCTAssertEqual(mock.selectNetworkCallCount, 1)
        }
    }

    func test_unchangedNetwork_sendsNoSelect() async throws {
        let container = try await createTestContainer()
        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mock = MockCardNetworkDetectionInteractor()
            let gate = NetworkSelectionGate()
            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                cardNetworkDetectionInteractor: mock,
                waitForNetworkSelection: gate.wait
            )

            scope.autoSelectDetectedNetwork(CardNetwork.visa.rawValue)
            try await releaseSelections(afterHolding: 1, on: gate)
            try await withTimeout(2.0) {
                while mock.selectNetworkCallCount < 1 { await Task.yield() }
            }

            scope.updateSelectedCardNetwork(CardNetwork.visa.rawValue)
            mock.emitNetworks([.visa, .cartesBancaires])
            try await withTimeout(2.0) {
                while scope.structuredState.availableNetworks.count < 2 { await Task.yield() }
            }

            XCTAssertEqual(gate.heldCount, 0)
            XCTAssertEqual(mock.selectNetworkCallCount, 1)
        }
    }

    func test_submit_dropsThePendingNetworkSelect() async throws {
        try await assertPendingNetworkSelectDropped { scope, _ in
            fillValidCard(scope)
            await scope.performSubmit()
        }
    }

    func test_failedSubmit_pickingTheSentNetworkAgain_sendsIt() async throws {
        let container = try await createTestContainer()
        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mockPaymentInteractor = MockProcessCardPaymentInteractor()
            mockPaymentInteractor.errorToThrow = PrimerError.unknown(message: "Payment failed")
            let mock = MockCardNetworkDetectionInteractor()
            let gate = NetworkSelectionGate()
            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                processCardPaymentInteractor: mockPaymentInteractor,
                cardNetworkDetectionInteractor: mock,
                waitForNetworkSelection: gate.wait
            )

            fillValidCard(scope)
            mock.emitNetworks([.cartesBancaires, .visa])
            try await releaseSelections(afterHolding: 1, on: gate)
            try await withTimeout(2.0) {
                while mock.selectNetworkCallCount < 1 { await Task.yield() }
            }

            scope.updateSelectedCardNetwork(CardNetwork.visa.rawValue)
            try await waitForHeldSelections(1, on: gate)
            await scope.performSubmit()
            gate.release()

            scope.updateSelectedCardNetwork(CardNetwork.cartesBancaires.rawValue)
            try await releaseSelections(afterHolding: 1, on: gate)
            try await withTimeout(2.0) {
                while mock.selectNetworkCallCount < 2 { await Task.yield() }
            }

            XCTAssertEqual(mockPaymentInteractor.lastCardData?.surchargeNetwork, .visa)
            XCTAssertEqual(mock.lastSelectedNetwork, .cartesBancaires)
            XCTAssertEqual(mock.selectNetworkCallCount, 2)
        }
    }

    func test_onBack_dropsThePendingNetworkSelect() async throws {
        try await assertPendingNetworkSelectDropped { scope, _ in
            scope.onBack()
        }
    }

    func test_cancel_dropsThePendingNetworkSelect() async throws {
        try await assertPendingNetworkSelectDropped { scope, _ in
            scope.cancel()
        }
    }

    func test_clearedNetworks_dropThePendingNetworkSelect() async throws {
        try await assertPendingNetworkSelectDropped { scope, mock in
            mock.emitNetworks([])
            try await withTimeout(2.0) {
                while scope.structuredState.selectedNetwork != nil { await Task.yield() }
            }
        }
    }

    private func assertPendingNetworkSelectDropped(
        by drop: (DefaultCardFormScope, MockCardNetworkDetectionInteractor) async throws -> Void
    ) async throws {
        let container = try await createTestContainer()
        try await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mock = MockCardNetworkDetectionInteractor()
            let gate = NetworkSelectionGate()
            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                cardNetworkDetectionInteractor: mock,
                waitForNetworkSelection: gate.wait
            )

            scope.autoSelectDetectedNetwork(CardNetwork.visa.rawValue)
            try await waitForHeldSelections(1, on: gate)
            try await drop(scope, mock)
            gate.release()
            await Task.yield()

            scope.autoSelectDetectedNetwork(CardNetwork.masterCard.rawValue)
            try await releaseSelections(afterHolding: 1, on: gate)
            try await withTimeout(2.0) {
                while mock.selectNetworkCallCount < 1 { await Task.yield() }
            }

            XCTAssertEqual(mock.lastSelectedNetwork, .masterCard)
            XCTAssertEqual(mock.selectNetworkCallCount, 1)
        }
    }

    // MARK: - Exhaustive Field Update Test

    func test_updateField_allFieldTypes_setsCorrectValues() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateField(.cardholderName, value: "John Doe")
            scope.updateField(.countryCode, value: "US")
            scope.updateField(.city, value: "Los Angeles")
            scope.updateField(.state, value: "CA")
            scope.updateField(.addressLine1, value: "123 Main St")
            scope.updateField(.addressLine2, value: "Apt 4B")
            scope.updateField(.firstName, value: "John")
            scope.updateField(.lastName, value: "Doe")
            scope.updateField(.email, value: "john@example.com")
            scope.updateField(.retailer, value: "Store A")
            scope.updateField(.otp, value: "123456")

            XCTAssertEqual(scope.getFieldValue(.cardholderName), "John Doe")
            XCTAssertEqual(scope.getFieldValue(.countryCode), "US")
            XCTAssertEqual(scope.getFieldValue(.city), "Los Angeles")
            XCTAssertEqual(scope.getFieldValue(.state), "CA")
            XCTAssertEqual(scope.getFieldValue(.addressLine1), "123 Main St")
            XCTAssertEqual(scope.getFieldValue(.addressLine2), "Apt 4B")
            XCTAssertEqual(scope.getFieldValue(.firstName), "John")
            XCTAssertEqual(scope.getFieldValue(.lastName), "Doe")
            XCTAssertEqual(scope.getFieldValue(.email), "john@example.com")
            XCTAssertEqual(scope.getFieldValue(.retailer), "Store A")
            XCTAssertEqual(scope.getFieldValue(.otp), "123456")
        }
    }

    // MARK: - Clear Field Error Tests

    func test_clearFieldError_removesError() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.setFieldError(.cardNumber, message: "Invalid card", errorCode: "INVALID")
            XCTAssertNotNil(scope.getFieldError(.cardNumber))

            scope.clearFieldError(.cardNumber)

            XCTAssertNil(scope.getFieldError(.cardNumber))
        }
    }

    // MARK: - Validation State Tests

    func test_updateValidationState_setsIsValid() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            XCTAssertFalse(scope.structuredState.isValid)

            scope.updateCardNumber(TestData.CardNumbers.validVisa)
            scope.updateCvv("123")
            scope.updateExpiryDate("12/30")
            scope.updateCardholderName("John Doe")

            scope.updateValidationState(
                cardNumber: true,
                cvv: true,
                expiry: true,
                cardholderName: true
            )

            XCTAssertTrue(scope.structuredState.isValid)
        }
    }

    func test_updateValidationState_invalidField_setsIsValidFalse() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateCardNumber(TestData.CardNumbers.validVisa)
            scope.updateCvv("123")
            scope.updateExpiryDate("12/30")
            scope.updateCardholderName("John Doe")

            scope.updateValidationState(
                cardNumber: false,
                cvv: true,
                expiry: true,
                cardholderName: true
            )

            XCTAssertFalse(scope.structuredState.isValid)
        }
    }

    // MARK: - Expiry Month/Year Tests

    func test_updateExpiryMonth_updatesOnlyMonth() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateExpiryDate("01/25")
            scope.updateExpiryMonth("12")

            XCTAssertEqual(scope.getFieldValue(.expiryDate), "12/25")
        }
    }

    func test_updateExpiryYear_updatesOnlyYear() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateExpiryDate("06/25")
            scope.updateExpiryYear("30")

            XCTAssertEqual(scope.getFieldValue(.expiryDate), "06/30")
        }
    }

    func test_updateExpiryMonth_withEmptyYear_handlesGracefully() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateExpiryMonth("12")

            XCTAssertEqual(scope.getFieldValue(.expiryDate), "12/")
        }
    }

    func test_updateExpiryYear_withEmptyMonth_handlesGracefully() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateExpiryYear("30")

            XCTAssertEqual(scope.getFieldValue(.expiryDate), "/30")
        }
    }

    // MARK: - Country Code Tests

    func test_updateCountryCode_setsCountryAndSelectedCountry() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateCountryCode("US")

            XCTAssertEqual(scope.getFieldValue(.countryCode), "US")
            XCTAssertNotNil(scope.structuredState.selectedCountry)
            XCTAssertEqual(scope.structuredState.selectedCountry?.code, "US")
            XCTAssertEqual(scope.structuredState.selectedCountry?.name, "United States of America")
            XCTAssertEqual(scope.structuredState.selectedCountry?.dialCode, "+1")
        }
    }

    func test_updateCountryCode_withoutDialCode_setsSelectedCountry() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateCountryCode("CW")

            XCTAssertEqual(scope.structuredState.selectedCountry, PrimerCountry(code: "CW", name: "Curaçao", flag: "🇨🇼"))
        }
    }

    func test_updateCountryCode_withLowercase_normalizesCorrectly() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateCountryCode("gb")

            XCTAssertEqual(scope.getFieldValue(.countryCode), "gb")
            XCTAssertNotNil(scope.structuredState.selectedCountry)
        }
    }

    func test_updateCountryCode_withInvalidCode_handlesGracefully() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateCountryCode("INVALID")

            XCTAssertEqual(scope.getFieldValue(.countryCode), "INVALID")
        }
    }

    // MARK: - Selected Card Network Tests

    func test_updateSelectedCardNetwork_setsNetworkCorrectly() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateSelectedCardNetwork("VISA")

            XCTAssertNotNil(scope.structuredState.selectedNetwork)
            XCTAssertEqual(scope.structuredState.selectedNetwork?.network, .visa)
        }
    }

    func test_updateSelectedCardNetwork_withMastercard_setsCorrectly() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateSelectedCardNetwork("MASTERCARD")

            XCTAssertNotNil(scope.structuredState.selectedNetwork)
            XCTAssertEqual(scope.structuredState.selectedNetwork?.network, .masterCard)
        }
    }

    func test_updateSelectedCardNetwork_withUnknown_clearsNetwork() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateSelectedCardNetwork("VISA")
            XCTAssertNotNil(scope.structuredState.selectedNetwork)

            scope.updateSelectedCardNetwork("OTHER")
            XCTAssertNil(scope.structuredState.selectedNetwork)
        }
    }

    // MARK: - Individual Validation State Methods Tests

    func test_updateCardNumberValidationState_updatesIsValid() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateCardNumber(TestData.CardNumbers.validVisa)
            scope.updateCvv("123")
            scope.updateExpiryDate("12/30")
            scope.updateCardholderName("John Doe")

            scope.updateValidationState(\.cardNumber, isValid: true)
            scope.updateValidationState(\.cvv, isValid: true)
            scope.updateValidationState(\.expiry, isValid: true)
            scope.updateValidationState(\.cardholderName, isValid: true)

            XCTAssertTrue(scope.structuredState.isValid)
        }
    }

    func test_updateCvvValidationState_invalidCvv_setsIsValidFalse() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateCardNumber(TestData.CardNumbers.validVisa)
            scope.updateCvv("123")
            scope.updateExpiryDate("12/30")
            scope.updateCardholderName("John Doe")

            scope.updateValidationState(\.cardNumber, isValid: true)
            scope.updateValidationState(\.cvv, isValid: false)
            scope.updateValidationState(\.expiry, isValid: true)
            scope.updateValidationState(\.cardholderName, isValid: true)

            XCTAssertFalse(scope.structuredState.isValid)
        }
    }

    func test_updateExpiryValidationState_invalidExpiry_setsIsValidFalse() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateCardNumber(TestData.CardNumbers.validVisa)
            scope.updateCvv("123")
            scope.updateExpiryDate("12/30")
            scope.updateCardholderName("John Doe")

            scope.updateValidationState(\.cardNumber, isValid: true)
            scope.updateValidationState(\.cvv, isValid: true)
            scope.updateValidationState(\.expiry, isValid: false)
            scope.updateValidationState(\.cardholderName, isValid: true)

            XCTAssertFalse(scope.structuredState.isValid)
        }
    }

    func test_updateCardholderNameValidationState_invalidName_setsIsValidFalse() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateCardNumber(TestData.CardNumbers.validVisa)
            scope.updateCvv("123")
            scope.updateExpiryDate("12/30")
            scope.updateCardholderName("John Doe")

            scope.updateValidationState(\.cardNumber, isValid: true)
            scope.updateValidationState(\.cvv, isValid: true)
            scope.updateValidationState(\.expiry, isValid: true)
            scope.updateValidationState(\.cardholderName, isValid: false)

            XCTAssertFalse(scope.structuredState.isValid)
        }
    }

    func test_updateBillingFieldValidationStates_doNotAffectIsValid() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateCardNumber(TestData.CardNumbers.validVisa)
            scope.updateCvv("123")
            scope.updateExpiryDate("12/30")
            scope.updateCardholderName("John Doe")

            scope.updateValidationState(\.cardNumber, isValid: true)
            scope.updateValidationState(\.cvv, isValid: true)
            scope.updateValidationState(\.expiry, isValid: true)
            scope.updateValidationState(\.cardholderName, isValid: true)

            scope.updateValidationState(\.postalCode, isValid: true)
            scope.updateValidationState(\.city, isValid: true)
            scope.updateValidationState(\.state, isValid: true)
            scope.updateValidationState(\.addressLine1, isValid: true)
            scope.updateValidationState(\.addressLine2, isValid: true)
            scope.updateValidationState(\.firstName, isValid: true)
            scope.updateValidationState(\.lastName, isValid: true)
            scope.updateValidationState(\.email, isValid: true)
            scope.updateValidationState(\.countryCode, isValid: true)

            XCTAssertTrue(scope.structuredState.isValid)
        }
    }

    func test_isValid_shownBillingFieldEmpty_isFalse() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope, configurationService: billingAddressConfiguration())

            fillBillingAddress(scope, except: .city)
            fillValidCard(scope)

            XCTAssertFalse(scope.structuredState.isValid)
        }
    }

    func test_isValid_onlyAddressLine2Empty_isTrue() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope, configurationService: billingAddressConfiguration())

            fillBillingAddress(scope, except: .addressLine2)
            fillValidCard(scope)

            XCTAssertTrue(scope.structuredState.isValid)
        }
    }

    func test_isValid_shownBillingFieldWithError_isFalse() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope, configurationService: billingAddressConfiguration())

            fillBillingAddress(scope, except: .addressLine2)
            scope.setFieldError(.postalCode, message: TestData.ErrorMessages.fieldInvalid)
            fillValidCard(scope)

            XCTAssertFalse(scope.structuredState.isValid)
            XCTAssertTrue(scope.structuredState.hasError(for: .postalCode))
        }
    }

    func test_isValid_requiredBillingFieldOnlySpaces_isFalse() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope, configurationService: billingAddressConfiguration())

            fillBillingAddress(scope, except: .city)
            scope.updateCity("   ")
            fillValidCard(scope)

            XCTAssertFalse(scope.structuredState.isValid)
        }
    }

    func test_isValid_billingErrorClearedAndValueFixed_isTrue() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope, configurationService: billingAddressConfiguration())
            fillValidCardFieldStates(scope)
            fillBillingAddress(scope, except: .addressLine2)
            scope.setFieldError(.postalCode, message: TestData.ErrorMessages.fieldInvalid)
            scope.updateFieldValidationState()
            XCTAssertFalse(scope.structuredState.isValid)

            scope.clearFieldError(.postalCode)
            scope.updatePostalCode(TestData.PostalCodes.validUK)

            XCTAssertTrue(scope.structuredState.isValid)
        }
    }

    func test_isValid_phoneNumberOptionOn_doesNotBlockPay() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                configurationService: billingAddressConfiguration(phoneNumber: true)
            )

            fillBillingAddress(scope, except: .addressLine2)
            fillValidCard(scope)

            XCTAssertFalse(scope.getFormConfiguration().billingFields.contains(.phoneNumber))
            XCTAssertTrue(scope.structuredState.isValid)
        }
    }

    func test_getFormConfiguration_billingOptionMissing_hidesTheField() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                configurationService: billingAddressConfiguration(
                    firstName: nil, lastName: nil, addressLine1: nil, addressLine2: nil, countryCode: nil, state: nil
                )
            )

            XCTAssertEqual(scope.getFormConfiguration().billingFields, [.postalCode, .city])
        }
    }

    private func billingAddressConfiguration(
        firstName: Bool? = true,
        lastName: Bool? = true,
        addressLine1: Bool? = true,
        addressLine2: Bool? = true,
        countryCode: Bool? = true,
        phoneNumber: Bool? = nil,
        state: Bool? = true
    ) -> MockConfigurationService {
        let mockConfig = MockConfigurationService.withDefaultConfiguration()
        mockConfig.billingAddressOptions = PrimerAPIConfiguration.CheckoutModule.PostalCodeOptions(
            firstName: firstName,
            lastName: lastName,
            city: true,
            postalCode: true,
            addressLine1: addressLine1,
            addressLine2: addressLine2,
            countryCode: countryCode,
            phoneNumber: phoneNumber,
            state: state
        )
        return mockConfig
    }

    private func fillValidCardFieldStates(_ scope: DefaultCardFormScope) {
        fillValidCard(scope)
        scope.updateValidationState(\.cardNumber, isValid: true)
        scope.updateValidationState(\.cvv, isValid: true)
        scope.updateValidationState(\.expiry, isValid: true)
        scope.updateValidationState(\.cardholderName, isValid: true)
    }

    private func fillBillingAddress(_ scope: DefaultCardFormScope, except skipped: PrimerInputElementType) {
        let address: [PrimerInputElementType: String] = [
            .countryCode: TestData.CountryCodes.gb,
            .firstName: TestData.FirstNames.valid,
            .lastName: TestData.LastNames.valid,
            .addressLine1: TestData.Addresses.valid,
            .addressLine2: TestData.Addresses.valid,
            .postalCode: TestData.PostalCodes.validUK,
            .city: TestData.Cities.valid,
            .state: TestData.States.validAbbreviation
        ]
        for (field, value) in address where field != skipped {
            scope.updateField(field, value: value)
        }
    }

    // MARK: - Form Configuration Tests

    func test_getFormConfiguration_returnsDefaultConfiguration() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            let config = scope.getFormConfiguration()

            XCTAssertTrue(config.cardFields.contains(.cardNumber))
            XCTAssertTrue(config.cardFields.contains(.expiryDate))
            XCTAssertTrue(config.cardFields.contains(.cvv))
            XCTAssertTrue(config.cardFields.contains(.cardholderName))
        }
    }

    // MARK: - Select Country Scope Tests

    func test_selectCountry_returnsSameInstance() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            let firstScope = scope.selectCountry
            let secondScope = scope.selectCountry

            XCTAssertTrue(firstScope === secondScope)
        }
    }

    // MARK: - Multiple Field Error Tests

    func test_setFieldError_multipleFields_tracksAll() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.setFieldError(.cardNumber, message: "Invalid card number", errorCode: "INVALID_CARD")
            scope.setFieldError(.cvv, message: "Invalid CVV", errorCode: "INVALID_CVV")
            scope.setFieldError(.expiryDate, message: "Invalid expiry", errorCode: "INVALID_EXPIRY")

            XCTAssertEqual(scope.structuredState.fieldErrors.count, 3)
            XCTAssertNotNil(scope.getFieldError(.cardNumber))
            XCTAssertNotNil(scope.getFieldError(.cvv))
            XCTAssertNotNil(scope.getFieldError(.expiryDate))
        }
    }

    func test_clearFieldError_onlyRemovesSpecificField() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.setFieldError(.cardNumber, message: "Invalid card number", errorCode: "INVALID_CARD")
            scope.setFieldError(.cvv, message: "Invalid CVV", errorCode: "INVALID_CVV")

            scope.clearFieldError(.cardNumber)

            XCTAssertNil(scope.getFieldError(.cardNumber))
            XCTAssertNotNil(scope.getFieldError(.cvv))
            XCTAssertEqual(scope.structuredState.fieldErrors.count, 1)
        }
    }

    func test_setFieldError_withNilErrorCode_setsError() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.setFieldError(.cardNumber, message: "Invalid card", errorCode: nil)

            XCTAssertEqual(scope.getFieldError(.cardNumber), "Invalid card")
        }
    }

    // MARK: - Empty Field Value Tests

    func test_updateCardNumber_withEmptyString_clearsField() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateCardNumber(TestData.CardNumbers.validVisa)
            XCTAssertEqual(scope.structuredState.data[.cardNumber], TestData.CardNumbers.validVisa)

            scope.updateCardNumber("")
            XCTAssertEqual(scope.structuredState.data[.cardNumber], "")
            XCTAssertEqual(scope.getFieldValue(.cardNumber), "")
        }
    }

    // MARK: - performSubmit Error Handling Tests

    func test_performSubmit_invalidExpiryFormat_handlesError() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateCardNumber(TestData.CardNumbers.validVisa)
            scope.updateCvv("123")
            scope.updateExpiryDate("invalid")
            scope.updateCardholderName("John Doe")

            // When
            await scope.performSubmit()

            // Then — should handle error gracefully, loading should be reset
            XCTAssertFalse(scope.structuredState.isLoading)
        }
    }

    func test_performSubmit_paymentInteractorFails_handlesError() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mockPaymentInteractor = MockProcessCardPaymentInteractor()
            mockPaymentInteractor.errorToThrow = PrimerError.unknown(message: "Payment failed")

            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                processCardPaymentInteractor: mockPaymentInteractor
            )

            scope.updateCardNumber(TestData.CardNumbers.validVisa)
            scope.updateCvv("123")
            scope.updateExpiryDate("12/30")
            scope.updateCardholderName("John Doe")

            // When
            await scope.performSubmit()

            // Then
            XCTAssertFalse(scope.structuredState.isLoading)
        }
    }

    func test_performSubmit_paymentFailureWithCheckoutData_reachesCheckoutScope() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let checkoutData = PrimerCheckoutData(
                payment: PrimerCheckoutDataPayment(
                    id: TestData.PaymentIds.pending, orderId: "order-1", paymentFailureReason: nil, status: "PENDING"
                )
            )
            let mockPaymentInteractor = MockProcessCardPaymentInteractor()
            mockPaymentInteractor.errorToThrow = PaymentFailure(error: .unknown(message: "3DS failed"), checkoutData: checkoutData)
            let scope = createCardFormScope(checkoutScope: checkoutScope, processCardPaymentInteractor: mockPaymentInteractor)

            scope.updateCardNumber(TestData.CardNumbers.validVisa)
            scope.updateCvv("123")
            scope.updateExpiryDate("12/30")
            scope.updateCardholderName("John Doe")

            // When
            await scope.performSubmit()

            // Then
            guard case let .failure(_, received) = checkoutScope.navigationState else {
                return XCTFail("Expected failure, got \(checkoutScope.navigationState)")
            }
            XCTAssertTrue(received === checkoutData)
        }
    }

    func test_performSubmit_tracksProcessingStartedBeforeSubmitted() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let analytics = MockTrackingAnalyticsInteractor()
            let scope = createCardFormScope(checkoutScope: checkoutScope, analyticsInteractor: analytics)
            fillValidCard(scope)

            // When
            await scope.performSubmit()

            // Then
            let tracked = await analytics.trackedEvents.map(\.eventType)
            XCTAssertEqual(tracked.filter { $0 == .paymentProcessingStarted || $0 == .paymentSubmitted },
                           [.paymentProcessingStarted, .paymentSubmitted])
        }
    }

    func test_performSubmit_merchantAborts_doesNotTrackSubmitted() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            checkoutScope.onBeforePaymentCreate = { _, decisionHandler in
                decisionHandler(.abortPaymentCreation(withErrorMessage: "blocked"))
            }
            let analytics = MockTrackingAnalyticsInteractor()
            let scope = createCardFormScope(checkoutScope: checkoutScope, analyticsInteractor: analytics)
            fillValidCard(scope)

            // When
            await scope.performSubmit()

            // Then
            let hasSubmitted = await analytics.hasTracked(.paymentSubmitted)
            XCTAssertFalse(hasSubmitted)
        }
    }

    private func fillValidCard(_ scope: DefaultCardFormScope) {
        scope.updateCardNumber(TestData.CardNumbers.validVisa)
        scope.updateCvv("123")
        scope.updateExpiryDate("12/30")
        scope.updateCardholderName("John Doe")
        scope.updateValidationState(cardNumber: true, cvv: true, expiry: true, cardholderName: true)
    }

    // MARK: - submit Guard Tests

    func test_submit_whenAlreadyLoading_doesNotSubmitAgain() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.structuredState.isLoading = true

            // When
            scope.submit()

            // Then — should bail out immediately since isLoading is true
            XCTAssertTrue(scope.structuredState.isLoading)
        }
    }

    func test_performSubmit_againWhileTheMerchantDecides_asksTheMerchantOnce() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            var decisions: [(PrimerPaymentCreationDecision) -> Void] = []
            checkoutScope.onBeforePaymentCreate = { _, decisionHandler in decisions.append(decisionHandler) }
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            // The Pay button calls performSubmit directly, so a double tap reaches it twice.
            let first = Task { await scope.performSubmit() }
            let second = Task { await scope.performSubmit() }
            for _ in 0..<20 { await Task.yield() }

            XCTAssertEqual(decisions.count, 1)
            decisions.forEach { $0(.abortPaymentCreation()) }
            await first.value
            await second.value
        }
    }

    func test_performSubmit_cancelledWhileTheMerchantDecides_keepsTheFormUsable() async throws {
        let container = try await createTestContainer()

        try await DIContainer.withContainer(container) {
            let checkoutScope = try await makeSettledCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)
            fillValidCard(scope)
            let card = PrimerPaymentMethodType.paymentCard.rawValue
            checkoutScope.updateNavigationState(.paymentMethod(card))
            var submit: Task<Void, Never>?

            _ = try await cancelWhileTheMerchantDecides(
                on: checkoutScope,
                start: { submit = Task { await scope.performSubmit() } },
                cancel: { submit?.cancel() }
            )

            XCTAssertFalse(scope.structuredState.isLoading)
            XCTAssertEqual(checkoutScope.currentNavigationState, .paymentMethod(card))
        }
    }

    func test_onBack_whileTheMerchantDecides_leavesAndALateAnswerStartsNoPayment() async throws {
        let container = try await createTestContainer()

        try await DIContainer.withContainer(container) {
            let checkoutScope = try await makeSettledCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)
            fillValidCard(scope)
            let coordinator = checkoutScope.checkoutNavigator.checkoutCoordinator
            coordinator.navigate(to: .paymentMethodSelection)
            coordinator.navigate(to: .paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue, .fromPaymentSelection))

            let decide = try await cancelWhileTheMerchantDecides(
                on: checkoutScope,
                start: { Task { await scope.performSubmit() } },
                cancel: scope.onBack
            )
            decide?(.continuePaymentCreation())
            await Task.yield()

            XCTAssertEqual(checkoutScope.currentNavigationState, .paymentMethodSelection)
            XCTAssertEqual(coordinator.navigationStack, [.paymentMethodSelection])
            XCTAssertFalse(scope.structuredState.isLoading)
        }
    }

    // A card form on the merchant's own page pays from the list, so leaving it changes no screen.
    func test_cancel_onTheMerchantsPageWhileTheMerchantDecides_dropsTheDecision() async throws {
        let container = try await createTestContainer()

        try await DIContainer.withContainer(container) {
            let checkoutScope = try await makeSettledCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)
            fillValidCard(scope)
            checkoutScope.updateNavigationState(.paymentMethodSelection)

            let decide = try await cancelWhileTheMerchantDecides(
                on: checkoutScope,
                start: { Task { await scope.performSubmit() } },
                cancel: scope.cancel
            )
            decide?(.continuePaymentCreation())
            await Task.yield()

            XCTAssertEqual(checkoutScope.currentNavigationState, .paymentMethodSelection)
            XCTAssertFalse(scope.structuredState.isLoading)
        }
    }

    // An idle form does not own the decision a saved card or a picked method waits on.
    func test_cancel_ofAnIdleFormWhileAPickWaitsOnTheMerchant_keepsThatDecision() async throws {
        try await assertIdleCancelKeepsTheDecision(on: .paymentMethodSelection)
    }

    func test_cancel_ofAnIdleFormWhileASavedCardWaitsOnTheMerchantForItsCvv_keepsThatDecision() async throws {
        try await assertIdleCancelKeepsTheDecision(on: .cvvRecapture)
    }

    private func assertIdleCancelKeepsTheDecision(on screen: CheckoutNavigationState) async throws {
        let container = try await createTestContainer()

        try await DIContainer.withContainer(container) {
            let checkoutScope = try await makeSettledCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)
            checkoutScope.updateNavigationState(screen)
            var decide: ((PrimerPaymentCreationDecision) -> Void)?
            checkoutScope.onBeforePaymentCreate = { _, decisionHandler in decide = decisionHandler }
            let otherPayment = Task { try await checkoutScope.invokeBeforePaymentCreate(paymentMethodType: PrimerPaymentMethodType.payPal.rawValue) }
            _ = try await awaitValue(checkoutScope.isAwaitingPaymentDecisionStream, equalTo: true)

            scope.cancel()
            decide?(.continuePaymentCreation())
            let outcome = await otherPayment.result

            XCTAssertNoThrow(try outcome.get())
            XCTAssertEqual(checkoutScope.currentNavigationState, screen)
        }
    }

    func test_cancel_whileTheMerchantDecides_leavesInOneTap() async throws {
        let container = try await createTestContainer()

        try await DIContainer.withContainer(container) {
            let checkoutScope = try await makeSettledCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)
            fillValidCard(scope)
            checkoutScope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue))

            let decide = try await cancelWhileTheMerchantDecides(
                on: checkoutScope,
                start: { Task { await scope.performSubmit() } },
                cancel: scope.cancel
            )
            decide?(.continuePaymentCreation())
            await Task.yield()

            XCTAssertEqual(checkoutScope.currentNavigationState, .paymentMethodSelection)
            XCTAssertFalse(scope.structuredState.isLoading)
        }
    }

    // MARK: - cancel Tests

    func test_cancel_fromSelection_returnsToSelectionNotDismissed() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            // When — card form was reached from the method list
            scope.cancel()

            // Then — cancel returns to the list (session alive), it does not dismiss the checkout
            XCTAssertNotEqual(checkoutScope.currentState, .dismissed)
            XCTAssertEqual(checkoutScope.currentNavigationState, .paymentMethodSelection)
        }
    }

    func test_cancel_whileAPaymentRuns_keepsTheForm() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)
            checkoutScope.updateNavigationState(.paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue))
            scope.structuredState.isLoading = true

            scope.cancel()

            XCTAssertEqual(checkoutScope.currentNavigationState, .paymentMethod(PrimerPaymentMethodType.paymentCard.rawValue))
        }
    }

    // MARK: - onBack Tests

    func test_onBack_whileAPaymentRuns_keepsTheForm() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)
            let coordinator = checkoutScope.checkoutNavigator.checkoutCoordinator
            coordinator.navigate(to: .paymentMethodSelection)
            coordinator.navigate(to: .vaultedPaymentMethods)
            scope.structuredState.isLoading = true

            scope.onBack()

            XCTAssertEqual(coordinator.navigationStack.count, 2)
        }
    }

    func test_onBack_fromPaymentSelection_navigatesBack() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            let coordinator = checkoutScope.checkoutNavigator.checkoutCoordinator
            coordinator.navigate(to: .paymentMethodSelection)
            coordinator.navigate(to: .vaultedPaymentMethods)
            XCTAssertEqual(coordinator.navigationStack.count, 2)

            // When — fromPaymentSelection context shows the back button, so onBack pops
            scope.onBack()

            // Then
            XCTAssertEqual(coordinator.navigationStack.count, 1)
            XCTAssertEqual(coordinator.currentRoute, .paymentMethodSelection)
        }
    }

    func test_getFormConfiguration_withBillingAddress_includesBillingFields() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                configurationService: billingAddressConfiguration()
            )

            let config = scope.getFormConfiguration()

            XCTAssertTrue(config.requiresBillingAddress)
            XCTAssertFalse(config.billingFields.isEmpty)
            XCTAssertTrue(config.billingFields.contains(.postalCode))
        }
    }

    // Regression: the API-driven configuration was computed into a private property that only the
    // SDK's own renderer read, so a merchant reading `state.configuration` always got the static
    // default and could not learn which fields this session actually requires.
    func test_currentState_configuration_isSessionDerived_notTheStaticDefault() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                configurationService: billingAddressConfiguration()
            )

            XCTAssertNotEqual(scope.currentState.configuration, .default)
            XCTAssertTrue(scope.currentState.configuration.requiresBillingAddress)
            XCTAssertTrue(scope.currentState.configuration.billingFields.contains(.postalCode))
        }
    }

    func test_getFormConfiguration_withoutBillingAddress_hasEmptyBillingFields() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let mockConfig = MockConfigurationService.withDefaultConfiguration()
            mockConfig.billingAddressOptions = nil

            let scope = createCardFormScope(
                checkoutScope: checkoutScope,
                configurationService: mockConfig
            )

            let config = scope.getFormConfiguration()

            XCTAssertFalse(config.requiresBillingAddress)
            XCTAssertTrue(config.billingFields.isEmpty)
        }
    }

    // MARK: - getCardNetworkForCvv Tests

    func test_getCardNetworkForCvv_withSelectedNetwork_returnsSelected() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateSelectedCardNetwork("VISA")

            let network = scope.getCardNetworkForCvv()
            XCTAssertEqual(network, .visa)
        }
    }

    func test_getCardNetworkForCvv_noSelectedNetwork_derivesFromCardNumber() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateCardNumber(TestData.CardNumbers.validVisa)

            let network = scope.getCardNetworkForCvv()
            XCTAssertEqual(network, .visa)
        }
    }

    // MARK: - updateField Default Case Tests

    func test_updateField_unknownType_isIgnored() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            // When — unknown type hits the default case
            scope.updateField(.unknown, value: "test")

            // Then — the value is not stored
            XCTAssertEqual(scope.getFieldValue(.unknown), "")
        }
    }

    // MARK: - Postal Code Update Tests

    func test_updatePostalCode_setsValue() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updatePostalCode("10001")

            XCTAssertEqual(scope.getFieldValue(.postalCode), "10001")
        }
    }

    // MARK: - updateField via Switch Cases Tests

    func test_updateField_cardNumber_delegatesToUpdateCardNumber() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateField(.cardNumber, value: TestData.CardNumbers.validVisa)

            XCTAssertEqual(scope.structuredState.data[.cardNumber], TestData.CardNumbers.validVisa)
        }
    }

    func test_updateField_cvv_delegatesToUpdateCvv() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateField(.cvv, value: "999")

            XCTAssertEqual(scope.structuredState.data[.cvv], "999")
        }
    }

    func test_updateField_expiryDate_delegatesToUpdateExpiryDate() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateField(.expiryDate, value: "12/30")

            XCTAssertEqual(scope.getFieldValue(.expiryDate), "12/30")
        }
    }

    func test_updateField_postalCode_delegatesToUpdatePostalCode() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateField(.postalCode, value: "90210")

            XCTAssertEqual(scope.getFieldValue(.postalCode), "90210")
        }
    }

    // MARK: - Dismissal Mechanism and Card Form UI Options Tests

    func test_cardFormUIOptions_delegatesToCheckoutScope() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            // Default PrimerSettings doesn't set cardFormUIOptions
            XCTAssertNil(scope.cardFormUIOptions)
        }
    }
}

// MARK: - DefaultCardFormScope+Validation Tests

@available(iOS 15.0, *)
@MainActor
final class DefaultCardFormScopeValidationTests: XCTestCase {

    private func createTestContainer() async throws -> Container {
        try await ContainerTestHelpers.createTestContainer()
    }

    private func createCardFormScope(
        checkoutScope: DefaultCheckoutScope
    ) -> DefaultCardFormScope {
        DefaultCardFormScope(
            checkoutScope: checkoutScope,
            processCardPaymentInteractor: MockProcessCardPaymentInteractor(),
            validateInputInteractor: MockValidateInputInteractor(),
            cardNetworkDetectionInteractor: MockCardNetworkDetectionInteractor(),
            analyticsInteractor: MockAnalyticsInteractor(),
            configurationService: MockConfigurationService.withDefaultConfiguration()
        )
    }

    // MARK: - updateValidationState via KeyPath Tests

    func test_updateValidationState_keyPath_cardNumber_updatesFieldValidationStates() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            // Populate all required fields
            scope.updateCardNumber(TestData.CardNumbers.validVisa)
            scope.updateCvv("123")
            scope.updateExpiryDate("12/30")
            scope.updateCardholderName("John Doe")

            // When
            scope.updateValidationState(\.cardNumber, isValid: true)
            scope.updateValidationState(\.cvv, isValid: true)
            scope.updateValidationState(\.expiry, isValid: true)
            scope.updateValidationState(\.cardholderName, isValid: true)

            // Then
            XCTAssertTrue(scope.fieldValidationStates.cardNumber)
            XCTAssertTrue(scope.fieldValidationStates.cvv)
            XCTAssertTrue(scope.fieldValidationStates.expiry)
            XCTAssertTrue(scope.fieldValidationStates.cardholderName)
            XCTAssertTrue(scope.structuredState.isValid)
        }
    }

    func test_updateValidationState_keyPath_settingFalse_invalidatesForm() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateCardNumber(TestData.CardNumbers.validVisa)
            scope.updateCvv("123")
            scope.updateExpiryDate("12/30")
            scope.updateCardholderName("John Doe")

            // Set all valid first
            scope.updateValidationState(\.cardNumber, isValid: true)
            scope.updateValidationState(\.cvv, isValid: true)
            scope.updateValidationState(\.expiry, isValid: true)
            scope.updateValidationState(\.cardholderName, isValid: true)
            XCTAssertTrue(scope.structuredState.isValid)

            // When — invalidate one field
            scope.updateValidationState(\.cardNumber, isValid: false)

            // Then
            XCTAssertFalse(scope.structuredState.isValid)
        }
    }

    // MARK: - updateValidationStateIfNeeded Tests

    func test_updateValidationStateIfNeeded_cardNumber_mapsCorrectly() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            // When
            scope.updateValidationStateIfNeeded(for: .cardNumber, isValid: true)

            // Then
            XCTAssertTrue(scope.fieldValidationStates.cardNumber)
        }
    }

    func test_updateValidationStateIfNeeded_cvv_mapsCorrectly() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateValidationStateIfNeeded(for: .cvv, isValid: true)

            XCTAssertTrue(scope.fieldValidationStates.cvv)
        }
    }

    func test_updateValidationStateIfNeeded_expiryDate_mapsCorrectly() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateValidationStateIfNeeded(for: .expiryDate, isValid: true)

            XCTAssertTrue(scope.fieldValidationStates.expiry)
        }
    }

    func test_updateValidationStateIfNeeded_cardholderName_mapsCorrectly() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateValidationStateIfNeeded(for: .cardholderName, isValid: true)

            XCTAssertTrue(scope.fieldValidationStates.cardholderName)
        }
    }

    func test_updateValidationStateIfNeeded_billingFields_mapCorrectly() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            scope.updateValidationStateIfNeeded(for: .email, isValid: true)
            scope.updateValidationStateIfNeeded(for: .firstName, isValid: true)
            scope.updateValidationStateIfNeeded(for: .lastName, isValid: true)
            scope.updateValidationStateIfNeeded(for: .addressLine1, isValid: true)
            scope.updateValidationStateIfNeeded(for: .addressLine2, isValid: true)
            scope.updateValidationStateIfNeeded(for: .city, isValid: true)
            scope.updateValidationStateIfNeeded(for: .state, isValid: true)
            scope.updateValidationStateIfNeeded(for: .postalCode, isValid: true)
            scope.updateValidationStateIfNeeded(for: .countryCode, isValid: true)

            XCTAssertTrue(scope.fieldValidationStates.email)
            XCTAssertTrue(scope.fieldValidationStates.firstName)
            XCTAssertTrue(scope.fieldValidationStates.lastName)
            XCTAssertTrue(scope.fieldValidationStates.addressLine1)
            XCTAssertTrue(scope.fieldValidationStates.addressLine2)
            XCTAssertTrue(scope.fieldValidationStates.city)
            XCTAssertTrue(scope.fieldValidationStates.state)
            XCTAssertTrue(scope.fieldValidationStates.postalCode)
            XCTAssertTrue(scope.fieldValidationStates.countryCode)
        }
    }

    func test_updateValidationStateIfNeeded_unmappedType_doesNothing() async throws {
        let container = try await createTestContainer()

        await DIContainer.withContainer(container) {
            let checkoutScope = await ContainerTestHelpers.createMockCheckoutScope()
            let scope = createCardFormScope(checkoutScope: checkoutScope)

            // When — retailer, otp, unknown, all have no mapping
            scope.updateValidationStateIfNeeded(for: .retailer, isValid: true)
            scope.updateValidationStateIfNeeded(for: .otp, isValid: true)
            scope.updateValidationStateIfNeeded(for: .unknown, isValid: true)

            // Then — no field validation states should change
            XCTAssertFalse(scope.fieldValidationStates.cardNumber)
            XCTAssertFalse(scope.fieldValidationStates.cvv)
        }
    }
}

// MARK: - FieldValidationStates Tests

@available(iOS 15.0, *)
final class FieldValidationStatesTests: XCTestCase {

    func test_init_allFieldsDefaultToFalse() {
        // Given / When
        let states = FieldValidationStates()

        // Then
        XCTAssertFalse(states.cardNumber)
        XCTAssertFalse(states.cvv)
        XCTAssertFalse(states.expiry)
        XCTAssertFalse(states.cardholderName)
        XCTAssertFalse(states.postalCode)
        XCTAssertFalse(states.countryCode)
        XCTAssertFalse(states.city)
        XCTAssertFalse(states.state)
        XCTAssertFalse(states.addressLine1)
        XCTAssertFalse(states.addressLine2)
        XCTAssertFalse(states.firstName)
        XCTAssertFalse(states.lastName)
        XCTAssertFalse(states.email)
    }

    func test_equatable_sameValues_areEqual() {
        // Given
        var states1 = FieldValidationStates()
        states1.cardNumber = true
        var states2 = FieldValidationStates()
        states2.cardNumber = true

        // Then
        XCTAssertEqual(states1, states2)
    }

    func test_equatable_differentValues_areNotEqual() {
        // Given
        var states1 = FieldValidationStates()
        states1.cardNumber = true
        let states2 = FieldValidationStates()

        // Then
        XCTAssertNotEqual(states1, states2)
    }
}
