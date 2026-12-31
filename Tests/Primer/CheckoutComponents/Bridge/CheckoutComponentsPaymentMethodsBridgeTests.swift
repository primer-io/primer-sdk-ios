//
//  CheckoutComponentsPaymentMethodsBridgeTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import UIKit
import XCTest

@available(iOS 15.0, *)
final class CheckoutComponentsPaymentMethodsBridgeTests: XCTestCase {

    private var mockConfigurationService: MockConfigurationService!
    private var sut: CheckoutComponentsPaymentMethodsBridge!

    override func setUp() async throws {
        try await super.setUp()
        mockConfigurationService = MockConfigurationService()
        sut = makeSUT(canPayWithApplePay: true)
        // the bridge drops unregistered types, so the class must not depend on which tests ran before it
        await PaymentMethodRegistry.shared.reset()
        await CardPaymentMethod.register()
        await PayPalPaymentMethod.register()
        await ApplePayPaymentMethod.register()
    }

    override func tearDown() {
        sut = nil
        mockConfigurationService = nil
        super.tearDown()
    }

    // MARK: - Error Cases

    func test_execute_whenNoConfiguration_throwsMissingPrimerConfiguration() async {
        // Given
        mockConfigurationService.apiConfiguration = nil

        // When/Then
        do {
            _ = try await sut.execute()
            XCTFail("Expected error to be thrown")
        } catch let error as PrimerError {
            switch error {
            case .missingPrimerConfiguration:
                break // Expected error
            default:
                XCTFail("Expected missingPrimerConfiguration error, got \(error)")
            }
        } catch {
            XCTFail("Expected PrimerError, got \(error)")
        }
    }

    func test_execute_whenNoPaymentMethods_throwsMisconfiguredPaymentMethods() async {
        // Given
        mockConfigurationService.apiConfiguration = createConfiguration(paymentMethods: nil)

        // When/Then
        do {
            _ = try await sut.execute()
            XCTFail("Expected error to be thrown")
        } catch let error as PrimerError {
            switch error {
            case .misconfiguredPaymentMethods:
                break // Expected error
            default:
                XCTFail("Expected misconfiguredPaymentMethods error, got \(error)")
            }
        } catch {
            XCTFail("Expected PrimerError, got \(error)")
        }
    }

    func test_execute_whenEmptyPaymentMethods_throwsMisconfiguredPaymentMethods() async {
        // Given
        mockConfigurationService.apiConfiguration = createConfiguration(paymentMethods: [])

        // When/Then
        do {
            _ = try await sut.execute()
            XCTFail("Expected error to be thrown")
        } catch let error as PrimerError {
            switch error {
            case .misconfiguredPaymentMethods:
                break // Expected error
            default:
                XCTFail("Expected misconfiguredPaymentMethods error, got \(error)")
            }
        } catch {
            XCTFail("Expected PrimerError, got \(error)")
        }
    }

    // MARK: - Success & Field Mapping

    func test_execute_withValidPaymentMethods_mapsAllFieldsCorrectly() async throws {
        // Given
        let paymentMethods = [
            createPaymentMethod(type: "PAYMENT_CARD", name: "Card", processorConfigId: "config-123", surcharge: 150),
            createPaymentMethod(type: "PAYPAL", name: "PayPal")
        ]
        mockConfigurationService.apiConfiguration = createConfiguration(paymentMethods: paymentMethods)

        // When
        let result = try await sut.execute()

        // Then
        XCTAssertEqual(result.count, 2)

        let card = result[0]
        XCTAssertEqual(card.id, "PAYMENT_CARD")
        XCTAssertEqual(card.type, "PAYMENT_CARD")
        XCTAssertEqual(card.name, "Card")
        XCTAssertEqual(card.configId, "config-123")
        XCTAssertTrue(card.isEnabled)
        XCTAssertEqual(card.surcharge, 150)

        let paypal = result[1]
        XCTAssertEqual(paypal.id, "PAYPAL")
        XCTAssertEqual(paypal.type, "PAYPAL")
        XCTAssertEqual(paypal.name, "PayPal")
    }

    func test_execute_carriesLogoVariants() async throws {
        // Given
        let logo = PrimerTheme.BaseImage(colored: UIImage(), light: nil, dark: UIImage())
        let method = createPaymentMethod(type: "PAYMENT_CARD", name: "Card")
        method.baseLogoImage = logo
        method.displayMetadata = PrimerPaymentMethod.DisplayMetadata(
            button: .init(
                iconUrl: nil, backgroundColor: nil, cornerRadius: nil,
                borderWidth: nil, borderColor: nil, text: nil, textColor: nil))
        mockConfigurationService.apiConfiguration = createConfiguration(paymentMethods: [method])

        // When
        let result = try await sut.execute()

        // Then
        XCTAssertTrue(result.first?.logoVariants === logo)
    }

    func test_execute_carriesBackgroundAndTextColorVariants() async throws {
        // Given
        let background = PrimerTheme.BaseColors(coloredHex: "#FFC439", lightHex: "#FFFFFF", darkHex: "#000000")
        let text = PrimerTheme.BaseColors(coloredHex: nil, lightHex: "#000000", darkHex: "#FFFFFF")
        let method = createPaymentMethod(type: "PAYPAL", name: "PayPal")
        method.displayMetadata = PrimerPaymentMethod.DisplayMetadata(
            button: .init(
                iconUrl: nil, backgroundColor: background, cornerRadius: nil,
                borderWidth: nil, borderColor: nil, text: nil, textColor: text))
        mockConfigurationService.apiConfiguration = createConfiguration(paymentMethods: [method])

        // When
        let result = try await sut.execute()

        // Then
        XCTAssertTrue(result.first?.backgroundColorVariants === background)
        XCTAssertTrue(result.first?.textColorVariants === text)
    }

    // MARK: - Required Input Elements

    func test_execute_forPaymentCard_setsCardInputElements() async throws {
        // Given
        let paymentMethods = [createPaymentMethod(type: "PAYMENT_CARD", name: "Card")]
        mockConfigurationService.apiConfiguration = createConfiguration(paymentMethods: paymentMethods)

        // When
        let result = try await sut.execute()

        // Then
        let expectedElements: [PrimerInputElementType] = [.cardNumber, .cvv, .expiryDate, .cardholderName]
        XCTAssertEqual(result.first?.requiredInputElements, expectedElements)
    }

    func test_execute_forNonCardPaymentMethod_setsEmptyInputElements() async throws {
        // Given
        let paymentMethods = [createPaymentMethod(type: "PAYPAL", name: "PayPal")]
        mockConfigurationService.apiConfiguration = createConfiguration(paymentMethods: paymentMethods)

        // When
        let result = try await sut.execute()

        // Then
        XCTAssertTrue(result.first?.requiredInputElements.isEmpty ?? false)
    }

    // MARK: - Multiple Payment Methods

    func test_execute_withMultiplePaymentMethods_preservesOrder() async throws {
        // Given
        let paymentMethods = [
            createPaymentMethod(type: "PAYPAL", name: "PayPal"),
            createPaymentMethod(type: "PAYMENT_CARD", name: "Card"),
            createPaymentMethod(type: "APPLE_PAY", name: "Apple Pay")
        ]
        mockConfigurationService.apiConfiguration = createConfiguration(paymentMethods: paymentMethods)

        // When
        let result = try await sut.execute()

        // Then
        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(result[0].type, "PAYPAL")
        XCTAssertEqual(result[1].type, "PAYMENT_CARD")
        XCTAssertEqual(result[2].type, "APPLE_PAY")
    }

    // MARK: - Apple Pay Availability

    func test_execute_whenDeviceCannotPayWithApplePay_dropsApplePay() async throws {
        sut = makeSUT(canPayWithApplePay: false)
        mockConfigurationService.apiConfiguration = createConfiguration(paymentMethods: [
            createPaymentMethod(type: "PAYPAL", name: "PayPal"),
            createPaymentMethod(type: "APPLE_PAY", name: "Apple Pay"),
            createPaymentMethod(type: "PAYMENT_CARD", name: "Card")
        ])

        let result = try await sut.execute()

        XCTAssertEqual(result.map(\.type), ["PAYPAL", "PAYMENT_CARD"])
    }

    func test_execute_whenDeviceCanPayWithApplePay_keepsApplePay() async throws {
        mockConfigurationService.apiConfiguration = createConfiguration(paymentMethods: [
            createPaymentMethod(type: "PAYPAL", name: "PayPal"),
            createPaymentMethod(type: "APPLE_PAY", name: "Apple Pay"),
            createPaymentMethod(type: "PAYMENT_CARD", name: "Card")
        ])

        let result = try await sut.execute()

        XCTAssertEqual(result.map(\.type), ["PAYPAL", "APPLE_PAY", "PAYMENT_CARD"])
    }

    // GOOGLE_PAY is not registered in Checkout Components, so Apple Pay is the only method left.
    func test_execute_whenApplePayIsTheOnlyMethod_keepsApplePay() async throws {
        sut = makeSUT(canPayWithApplePay: false)
        mockConfigurationService.apiConfiguration = createConfiguration(paymentMethods: [
            createPaymentMethod(type: "APPLE_PAY", name: "Apple Pay"),
            createPaymentMethod(type: "GOOGLE_PAY", name: "Google Pay")
        ])

        let result = try await sut.execute()

        XCTAssertEqual(result.map(\.type), ["APPLE_PAY"])
    }

    // MARK: - Network Surcharges

    func test_execute_forNonCardPaymentMethod_networkSurchargesIsNil() async throws {
        // Given
        let paymentMethods = [createPaymentMethod(type: "PAYPAL", name: "PayPal")]
        mockConfigurationService.apiConfiguration = createConfiguration(paymentMethods: paymentMethods)

        // When
        let result = try await sut.execute()

        // Then
        XCTAssertNil(result.first?.networkSurcharges)
    }

    func test_execute_forPaymentCard_withNoClientSession_networkSurchargesIsNil() async throws {
        // Given
        let paymentMethods = [createPaymentMethod(type: "PAYMENT_CARD", name: "Card")]
        mockConfigurationService.apiConfiguration = createConfiguration(paymentMethods: paymentMethods)

        // When
        let result = try await sut.execute()

        // Then
        XCTAssertNil(result.first?.networkSurcharges)
    }

    // MARK: - Network Surcharges Array Format

    func test_execute_forPaymentCard_withNetworksArrayNestedSurcharge_extractsSurcharges() async throws {
        // Given
        let paymentMethods = [createPaymentMethod(type: "PAYMENT_CARD", name: "Card")]
        let networksArray: [[String: Any]] = [
            ["type": "VISA", "surcharge": ["amount": 100]],
            ["type": "MASTERCARD", "surcharge": ["amount": 150]]
        ]
        let clientSession = createClientSessionWithNetworks(networksArray: networksArray)
        mockConfigurationService.apiConfiguration = createConfiguration(
            paymentMethods: paymentMethods,
            clientSession: clientSession
        )

        // When
        let result = try await sut.execute()

        // Then
        XCTAssertNotNil(result.first?.networkSurcharges)
        XCTAssertEqual(result.first?.networkSurcharges?["VISA"], 100)
        XCTAssertEqual(result.first?.networkSurcharges?["MASTERCARD"], 150)
    }

    func test_execute_forPaymentCard_withNetworksArrayDirectSurcharge_extractsSurcharges() async throws {
        // Given
        let paymentMethods = [createPaymentMethod(type: "PAYMENT_CARD", name: "Card")]
        let networksArray: [[String: Any]] = [
            ["type": "VISA", "surcharge": 200],
            ["type": "AMEX", "surcharge": 300]
        ]
        let clientSession = createClientSessionWithNetworks(networksArray: networksArray)
        mockConfigurationService.apiConfiguration = createConfiguration(
            paymentMethods: paymentMethods,
            clientSession: clientSession
        )

        // When
        let result = try await sut.execute()

        // Then
        XCTAssertNotNil(result.first?.networkSurcharges)
        XCTAssertEqual(result.first?.networkSurcharges?["VISA"], 200)
        XCTAssertEqual(result.first?.networkSurcharges?["AMEX"], 300)
    }

    func test_execute_forPaymentCard_withZeroSurcharges_returnsNil() async throws {
        // Given
        let paymentMethods = [createPaymentMethod(type: "PAYMENT_CARD", name: "Card")]
        let networksArray: [[String: Any]] = [
            ["type": "VISA", "surcharge": 0],
            ["type": "MASTERCARD", "surcharge": ["amount": 0]]
        ]
        let clientSession = createClientSessionWithNetworks(networksArray: networksArray)
        mockConfigurationService.apiConfiguration = createConfiguration(
            paymentMethods: paymentMethods,
            clientSession: clientSession
        )

        // When
        let result = try await sut.execute()

        // Then
        XCTAssertNil(result.first?.networkSurcharges)
    }

    // MARK: - Network Surcharges Dict Format

    func test_execute_forPaymentCard_withNetworksDictNestedSurcharge_extractsSurcharges() async throws {
        // Given
        let paymentMethods = [createPaymentMethod(type: "PAYMENT_CARD", name: "Card")]
        let networksDict: [String: [String: Any]] = [
            "VISA": ["surcharge": ["amount": 100]],
            "MASTERCARD": ["surcharge": ["amount": 200]]
        ]
        let clientSession = createClientSessionWithNetworks(networksDict: networksDict)
        mockConfigurationService.apiConfiguration = createConfiguration(
            paymentMethods: paymentMethods,
            clientSession: clientSession
        )

        // When
        let result = try await sut.execute()

        // Then
        XCTAssertNotNil(result.first?.networkSurcharges)
        XCTAssertEqual(result.first?.networkSurcharges?["VISA"], 100)
        XCTAssertEqual(result.first?.networkSurcharges?["MASTERCARD"], 200)
    }

    func test_execute_forPaymentCard_withNetworksDictDirectSurcharge_extractsSurcharges() async throws {
        // Given
        let paymentMethods = [createPaymentMethod(type: "PAYMENT_CARD", name: "Card")]
        let networksDict: [String: [String: Any]] = [
            "VISA": ["surcharge": 150],
            "DISCOVER": ["surcharge": 250]
        ]
        let clientSession = createClientSessionWithNetworks(networksDict: networksDict)
        mockConfigurationService.apiConfiguration = createConfiguration(
            paymentMethods: paymentMethods,
            clientSession: clientSession
        )

        // When
        let result = try await sut.execute()

        // Then
        XCTAssertNotNil(result.first?.networkSurcharges)
        XCTAssertEqual(result.first?.networkSurcharges?["VISA"], 150)
        XCTAssertEqual(result.first?.networkSurcharges?["DISCOVER"], 250)
    }

    // MARK: - Network Surcharges Edge Cases

    func test_execute_forPaymentCard_withMissingNetworkType_skipsInvalidEntries() async throws {
        // Given
        let paymentMethods = [createPaymentMethod(type: "PAYMENT_CARD", name: "Card")]
        let networksArray: [[String: Any]] = [
            ["surcharge": 100], // Missing type
            ["type": "VISA", "surcharge": 200]
        ]
        let clientSession = createClientSessionWithNetworks(networksArray: networksArray)
        mockConfigurationService.apiConfiguration = createConfiguration(
            paymentMethods: paymentMethods,
            clientSession: clientSession
        )

        // When
        let result = try await sut.execute()

        // Then
        XCTAssertEqual(result.first?.networkSurcharges?.count, 1)
        XCTAssertEqual(result.first?.networkSurcharges?["VISA"], 200)
    }

    // MARK: - Missing SDK Modules

    #if !canImport(PrimerIPay88MYSDK)
        func test_execute_withIPay88AndNoModule_dropsItAndWarnsWithModuleName() async throws {
            let spy = installLogSpy()
            mockConfigurationService.apiConfiguration = createConfiguration(paymentMethods: [
                createPaymentMethod(type: "PAYMENT_CARD", name: "Card"),
                createPaymentMethod(type: "IPAY88_CARD", name: "iPay88")
            ])

            let result = try await sut.execute()

            XCTAssertEqual(result.map(\.type), ["PAYMENT_CARD"])
            XCTAssertEqual(spy.warnings.filter { $0.contains("PrimerIPay88MYSDK") }.count, 1)
        }
    #endif

    #if !canImport(PrimerKlarnaSDK)
        func test_execute_withKlarnaAndNoModule_dropsItAndWarnsWithModuleName() async throws {
            let spy = installLogSpy()
            mockConfigurationService.apiConfiguration = createConfiguration(paymentMethods: [
                createPaymentMethod(type: "PAYMENT_CARD", name: "Card"),
                createPaymentMethod(type: "KLARNA", name: "Klarna")
            ])

            let result = try await sut.execute()

            XCTAssertEqual(result.map(\.type), ["PAYMENT_CARD"])
            XCTAssertEqual(spy.warnings.filter { $0.contains("PrimerKlarnaSDK") }.count, 1)
        }
    #endif

    #if !canImport(PrimerNolPaySDK)
        func test_execute_withNolPayAndNoModule_dropsItAndWarnsWithModuleName() async throws {
            let spy = installLogSpy()
            mockConfigurationService.apiConfiguration = createConfiguration(paymentMethods: [
                createPaymentMethod(type: "PAYMENT_CARD", name: "Card"),
                createPaymentMethod(type: "NOL_PAY", name: "Nol Pay")
            ])

            let result = try await sut.execute()

            XCTAssertEqual(result.map(\.type), ["PAYMENT_CARD"])
            XCTAssertEqual(spy.warnings.filter { $0.contains("PrimerNolPaySDK") }.count, 1)
        }
    #endif

    func test_execute_withoutOptionalMethods_logsNoModuleWarning() async throws {
        let spy = installLogSpy()
        mockConfigurationService.apiConfiguration = createConfiguration(paymentMethods: [
            createPaymentMethod(type: "PAYMENT_CARD", name: "Card")
        ])

        _ = try await sut.execute()

        XCTAssertTrue(spy.warnings.filter { $0.contains("is missing") }.isEmpty)
    }

    func test_missingWarnings_warnsOnlyForAConfiguredMethodWithoutItsModule() {
        let unlinked = OptionalSDKModule(paymentMethodType: "IPAY88_CARD", isLinked: false, missingWarning: "unlinked")
        let linked = OptionalSDKModule(paymentMethodType: "KLARNA", isLinked: true, missingWarning: "linked")

        XCTAssertEqual(OptionalSDKModule.missingWarnings(for: ["IPAY88_CARD", "KLARNA"], modules: [unlinked, linked]), ["unlinked"])
        XCTAssertEqual(OptionalSDKModule.missingWarnings(for: ["PAYMENT_CARD"], modules: [unlinked, linked]), [])
    }

    // MARK: - iPay88 Listing Data

    func test_execute_withIPay88AndAnIncompleteSession_hidesItAndSaysWhy() async throws {
        await IPay88PaymentMethod.register()
        let spy = installLogSpy()
        mockConfigurationService.amount = 123_456
        mockConfigurationService.apiConfiguration = createConfiguration(
            paymentMethods: [createPaymentMethod(type: "PAYMENT_CARD", name: "Card"), IPay88TestData.paymentMethod()],
            clientSession: iPay88ClientSession(customer: nil)
        )

        let result = try await sut.execute()

        XCTAssertEqual(result.map(\.type), ["PAYMENT_CARD"])
        let warning = try XCTUnwrap(spy.warnings.first { $0.contains("cannot be presented") })
        XCTAssertTrue(warning.contains("customer.firstName, customer.lastName, customer.emailAddress"))
    }

    func test_execute_withIPay88AndACompleteSession_listsIt() async throws {
        await IPay88PaymentMethod.register()
        mockConfigurationService.amount = 123_456
        mockConfigurationService.apiConfiguration = createConfiguration(
            paymentMethods: [IPay88TestData.paymentMethod()],
            clientSession: iPay88ClientSession(customer: IPay88TestData.customer())
        )

        let result = try await sut.execute()

        XCTAssertEqual(result.map(\.type), ["IPAY88_CARD"])
    }

    // MARK: - Helpers

    private func iPay88ClientSession(customer: ClientSession.Customer?) -> ClientSession.APIResponse {
        ClientSession.APIResponse(clientSessionId: "cs-123", paymentMethod: nil, order: IPay88TestData.order(), customer: customer, testId: nil)
    }

    private func installLogSpy() -> WarningLogSpy {
        let spy = WarningLogSpy()
        let previous = PrimerLogging.shared.logger
        PrimerLogging.shared.logger = spy
        addTeardownBlock { PrimerLogging.shared.logger = previous }
        return spy
    }

    private func createConfiguration(
        paymentMethods: [PrimerPaymentMethod]?,
        clientSession: ClientSession.APIResponse? = nil
    ) -> PrimerAPIConfiguration {
        PrimerAPIConfiguration(
            coreUrl: "https://core.primer.io",
            pciUrl: "https://pci.primer.io",
            binDataUrl: "https://bindata.primer.io",
            assetsUrl: "https://assets.staging.core.primer.io",
            clientSession: clientSession,
            paymentMethods: paymentMethods,
            primerAccountId: nil,
            keys: nil,
            checkoutModules: nil
        )
    }

    private func createPaymentMethod(
        type: String,
        name: String,
        processorConfigId: String? = nil,
        surcharge: Int? = nil
    ) -> PrimerPaymentMethod {
        PrimerPaymentMethod(
            id: "pm-\(type)",
            implementationType: .nativeSdk,
            type: type,
            name: name,
            processorConfigId: processorConfigId,
            surcharge: surcharge,
            options: nil,
            displayMetadata: nil
        )
    }

    private func makeSUT(canPayWithApplePay: Bool) -> CheckoutComponentsPaymentMethodsBridge {
        CheckoutComponentsPaymentMethodsBridge(configurationService: mockConfigurationService) { canPayWithApplePay }
    }

    private func createClientSessionWithNetworks(
        networksArray: [[String: Any]]? = nil,
        networksDict: [String: [String: Any]]? = nil
    ) -> ClientSession.APIResponse {
        var paymentCardOption: [String: Any] = ["type": "PAYMENT_CARD"]
        if let networksArray {
            paymentCardOption["networks"] = networksArray
        } else if let networksDict {
            paymentCardOption["networks"] = networksDict
        }

        let paymentMethod = ClientSession.PaymentMethod(
            vaultOnSuccess: false,
            options: [paymentCardOption],
            orderedAllowedCardNetworks: nil,
            descriptor: nil
        )

        return ClientSession.APIResponse(
            clientSessionId: "cs-123",
            paymentMethod: paymentMethod,
            order: nil,
            customer: nil,
            testId: nil
        )
    }
}

private final class WarningLogSpy: PrimerLogger {
    var logLevel: LogLevel = .warning
    private(set) var warnings: [String] = []

    func log(level: LogLevel, message: String, userInfo: Encodable?, metadata: PrimerLogMetadata) {
        if level == .warning { warnings.append(message) }
    }
}
