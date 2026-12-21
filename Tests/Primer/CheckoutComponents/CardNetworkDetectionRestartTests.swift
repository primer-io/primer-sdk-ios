//
//  CardNetworkDetectionRestartTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import UIKit
import XCTest

@available(iOS 15.0, *)
@MainActor
final class CardNetworkDetectionRestartTests: XCTestCase {

    private var text = ""
    private var cardNetwork: CardNetwork = .unknown
    private var isValid = false
    private var errorMessage: String?
    private var isFocused = false
    private let detection = MockCardNetworkDetectionInteractor()
    private lazy var field = SecureTextField()

    override func setUp() async throws {
        try await super.setUp()
        SDKSessionHelper.setUp(allowedCardNetworks: ["VISA"])
        await ContainerTestHelpers.resetSharedContainer()
    }

    override func tearDown() async throws {
        SDKSessionHelper.tearDown()
        await ContainerTestHelpers.resetSharedContainer()
        try await super.tearDown()
    }

    func test_cardPickedAgainAfterClosing_followsTheNextCardNumber() async throws {
        let (scope, coordinator) = await makeField()
        paste(TestData.CardNumbers.validAmex, with: coordinator)
        try await emit([.amex], to: scope)

        let detectionsBefore = detection.detectNetworksCallCount
        scope.cancel()
        scope.start()
        XCTAssertTrue(scope.structuredState.availableNetworks.isEmpty)
        // The number is still typed, so its networks are detected again without a keystroke.
        try await withTimeout(2.0) {
            while self.detection.detectNetworksCallCount == detectionsBefore {
                try Task.checkCancellation()
                await Task.yield()
            }
        }

        paste(TestData.CardNumbers.validVisaAlternate, with: coordinator)
        try await emit([.visa], to: scope)
        coordinator.availableNetworksDidChange([.visa])
        await leaveField(with: coordinator)

        XCTAssertEqual(scope.currentState.availableNetworks.map(\.network), [.visa])
        XCTAssertTrue(isValid)
        XCTAssertNil(errorMessage)
    }

    func test_start_withoutCancel_keepsTheDetectedNetworks() async throws {
        let (scope, coordinator) = await makeField()
        paste(TestData.CardNumbers.validVisaAlternate, with: coordinator)
        try await emit([.visa], to: scope)

        scope.start()

        XCTAssertEqual(scope.structuredState.availableNetworks.map(\.network), [.visa])
    }

    // MARK: - Helpers

    private func makeField() async -> (DefaultCardFormScope, CardNumberTextField.Coordinator) {
        let scope = DefaultCardFormScope(
            checkoutScope: await ContainerTestHelpers.createMockCheckoutScope(),
            presentationContext: .fromPaymentSelection,
            processCardPaymentInteractor: MockProcessCardPaymentInteractor(),
            validateInputInteractor: MockValidateInputInteractor(),
            cardNetworkDetectionInteractor: detection,
            analyticsInteractor: MockAnalyticsInteractor(),
            configurationService: MockConfigurationService.withDefaultConfiguration()
        )
        let coordinator = CardNumberTextField.Coordinator(
            scope: scope,
            validationService: DefaultValidationService(),
            cardNumber: binding(\.text),
            cardNetwork: binding(\.cardNetwork),
            isValid: binding(\.isValid),
            errorMessage: binding(\.errorMessage),
            isFocused: binding(\.isFocused)
        )
        return (scope, coordinator)
    }

    private func paste(_ digits: String, with coordinator: CardNumberTextField.Coordinator) {
        let formatted = CardNumberFormatter.format(text, for: cardNetwork)
        field.internalText = formatted
        _ = coordinator.textField(field, shouldChangeCharactersIn: NSRange(location: 0, length: formatted.count), replacementString: digits)
    }

    private func emit(_ networks: [CardNetwork], to scope: DefaultCardFormScope) async throws {
        detection.emitNetworks(networks)
        try await withTimeout(2.0) {
            while scope.structuredState.availableNetworks.map(\.network) != networks {
                try Task.checkCancellation()
                await Task.yield()
            }
        }
    }

    private func leaveField(with coordinator: CardNumberTextField.Coordinator) async {
        coordinator.textFieldDidEndEditing(field)
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    private func binding<Value>(_ keyPath: ReferenceWritableKeyPath<CardNetworkDetectionRestartTests, Value>) -> Binding<Value> {
        Binding(get: { self[keyPath: keyPath] }, set: { self[keyPath: keyPath] = $0 })
    }
}

// MARK: - Repository streams

@available(iOS 15.0, *)
@MainActor
final class HeadlessRepositoryStreamRestartTests: XCTestCase {

    func test_networkDetectionStream_afterItsConsumerIsCancelled_isFreshAndWorks() async throws {
        let repository = HeadlessRepositoryImpl()
        let consumer = Task { for await _ in repository.getNetworkDetectionStream() {} }
        consumer.cancel()
        await consumer.value

        let stream = repository.getNetworkDetectionStream()
        repository.networkDetectionContinuation.yield([.visa])

        var iterator = stream.makeAsyncIterator()
        let networks = await iterator.next()
        XCTAssertEqual(networks, [.visa])
    }

    func test_binDataStream_afterItsConsumerIsCancelled_isFreshAndWorks() async throws {
        let repository = HeadlessRepositoryImpl()
        let consumer = Task { for await _ in repository.getBinDataStream() {} }
        consumer.cancel()
        await consumer.value

        let stream = repository.getBinDataStream()
        repository.binDataContinuation.yield(PrimerBinData(preferred: nil, alternatives: [], status: .complete, firstDigits: "4111"))

        var iterator = stream.makeAsyncIterator()
        let binData = await iterator.next()
        XCTAssertEqual(binData?.firstDigits, "4111")
    }

    func test_networkDetectionStream_requestedAgain_endsTheEarlierConsumer() async throws {
        let repository = HeadlessRepositoryImpl()
        var earlierEnded = false
        let earlier = Task { @MainActor in
            for await _ in repository.getNetworkDetectionStream() {}
            earlierEnded = true
        }
        await Task.yield()

        _ = repository.getNetworkDetectionStream()

        try await withTimeout(2.0) {
            while !earlierEnded {
                try Task.checkCancellation()
                await Task.yield()
            }
        }
        earlier.cancel()
    }

    func test_networkDetectionStream_requestedAgain_reportsTheSameNetworksAgain() async throws {
        SDKSessionHelper.setUp()
        defer { SDKSessionHelper.tearDown() }
        let repository = HeadlessRepositoryImpl()
        let first = repository.getNetworkDetectionStream()
        try deliver([.visa], to: repository)
        var firstIterator = first.makeAsyncIterator()
        _ = await firstIterator.next()

        // A retained card number is detected again for the new consumer, so the old networks must not be deduplicated.
        let second = repository.getNetworkDetectionStream()
        try deliver([.visa], to: repository)

        let networks = try await withTimeout(2.0) {
            var iterator = second.makeAsyncIterator()
            return await iterator.next()
        }
        XCTAssertEqual(networks, [.visa])
    }

    private func deliver(_ networks: [CardNetwork], to repository: HeadlessRepositoryImpl) throws {
        let metadata = PrimerCardNumberEntryMetadata(
            source: .local,
            selectableCardNetworks: nil,
            detectedCardNetworks: networks.map { PrimerCardNetwork(displayName: $0.displayName, network: $0) }
        )
        let rawDataManager = try PrimerHeadlessUniversalCheckout.RawDataManager(paymentMethodType: "PAYMENT_CARD")
        repository.primerRawDataManager(
            rawDataManager,
            didReceiveMetadata: metadata,
            forState: PrimerCardNumberEntryState(cardNumber: "4242424242424242")
        )
    }
}
