//
//  PrimerCardFormStateTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import XCTest

@available(iOS 15.0, *)
final class PrimerCardFormStateTests: XCTestCase {

    // MARK: - CardFormConfiguration Tests

    func test_defaultConfiguration_hasStandardCardFields() {
        // Given
        let config = CardFormConfiguration.default

        // Then
        XCTAssertTrue(config.cardFields.contains(.cardNumber))
        XCTAssertTrue(config.cardFields.contains(.expiryDate))
        XCTAssertTrue(config.cardFields.contains(.cvv))
        XCTAssertTrue(config.cardFields.contains(.cardholderName))
        XCTAssertTrue(config.billingFields.isEmpty)
        XCTAssertFalse(config.requiresBillingAddress)
    }

    func test_configuration_allFields_combinesCardAndBilling() {
        // Given
        let config = CardFormConfiguration(
            cardFields: [.cardNumber, .cvv],
            billingFields: [.firstName, .lastName],
            requiresBillingAddress: true
        )

        // When
        let allFields = config.allFields

        // Then
        XCTAssertEqual(allFields.count, 4)
        XCTAssertEqual(allFields[0], .cardNumber)
        XCTAssertEqual(allFields[1], .cvv)
        XCTAssertEqual(allFields[2], .firstName)
        XCTAssertEqual(allFields[3], .lastName)
    }

    func test_configuration_equality() {
        let config1 = CardFormConfiguration(cardFields: [.cardNumber], billingFields: [.email])
        let config2 = CardFormConfiguration(cardFields: [.cardNumber], billingFields: [.email])
        let config3 = CardFormConfiguration(cardFields: [.cvv])

        XCTAssertEqual(config1, config2)
        XCTAssertNotEqual(config1, config3)
    }

    // MARK: - FieldError Tests

    func test_fieldError_equality_sameFieldAndMessage_areEqual() {
        let error1 = FieldError(fieldType: .cardNumber, message: "Invalid", errorCode: "E001")
        let error2 = FieldError(fieldType: .cardNumber, message: "Invalid", errorCode: "E001")

        XCTAssertEqual(error1, error2)
    }

    func test_fieldError_equality_differentField_areNotEqual() {
        let error1 = FieldError(fieldType: .cardNumber, message: "Invalid")
        let error2 = FieldError(fieldType: .cvv, message: "Invalid")

        XCTAssertNotEqual(error1, error2)
    }

    func test_fieldError_equality_differentMessage_areNotEqual() {
        let error1 = FieldError(fieldType: .cardNumber, message: "Invalid")
        let error2 = FieldError(fieldType: .cardNumber, message: "Required")

        XCTAssertNotEqual(error1, error2)
    }

    func test_fieldError_identifiable_hasDeterministicId() {
        let error1 = FieldError(fieldType: .cardNumber, message: "Invalid")
        let error2 = FieldError(fieldType: .cardNumber, message: "Different message")
        let error3 = FieldError(fieldType: .expiryDate, message: "Invalid")

        XCTAssertEqual(error1.id, error2.id)
        XCTAssertNotEqual(error1.id, error3.id)
    }

    // MARK: - FormData Tests

    func test_formData_subscript_getAndSet() {
        // Given
        var formData = FormData()

        // When
        formData[.cardNumber] = "4111111111111111"

        // Then
        XCTAssertEqual(formData[.cardNumber], "4111111111111111")
    }

    func test_formData_subscript_defaultsToEmptyString() {
        let formData = FormData()
        XCTAssertEqual(formData[.cardNumber], "")
    }

    func test_formData_initWithDictionary() {
        // Given
        let data: [PrimerInputElementType: String] = [
            .cardNumber: "4111",
            .cvv: "123",
        ]

        // When
        let formData = FormData(data)

        // Then
        XCTAssertEqual(formData[.cardNumber], "4111")
        XCTAssertEqual(formData[.cvv], "123")
        XCTAssertEqual(formData.dictionary.count, 2)
    }

    func test_formData_equality() {
        let data1 = FormData([.cardNumber: "4111"])
        let data2 = FormData([.cardNumber: "4111"])
        let data3 = FormData([.cardNumber: "5111"])

        XCTAssertEqual(data1, data2)
        XCTAssertNotEqual(data1, data3)
    }

    // MARK: - PrimerCountry Tests

    func test_country_equality_sameData_areEqual() {
        let country1 = PrimerCountry(code: "US", name: "United States", flag: "🇺🇸", dialCode: "+1")
        let country2 = PrimerCountry(code: "US", name: "United States", flag: "🇺🇸", dialCode: "+1")

        XCTAssertEqual(country1, country2)
    }

    func test_country_equality_differentCode_areNotEqual() {
        let country1 = PrimerCountry(code: "US", name: "United States")
        let country2 = PrimerCountry(code: "GB", name: "United Kingdom")

        XCTAssertNotEqual(country1, country2)
    }

    func test_country_identifiable_hasDeterministicId() {
        let country1 = PrimerCountry(code: "US", name: "United States")
        let country2 = PrimerCountry(code: "US", name: "USA")
        let country3 = PrimerCountry(code: "GB", name: "United Kingdom")

        XCTAssertEqual(country1.id, country2.id)
        XCTAssertNotEqual(country1.id, country3.id)
    }

    // MARK: - PrimerCardFormState Tests

    func test_state_defaultInit_hasExpectedDefaults() {
        let state = PrimerCardFormState()

        XCTAssertEqual(state.configuration, .default)
        XCTAssertTrue(state.fieldErrors.isEmpty)
        XCTAssertFalse(state.isLoading)
        XCTAssertFalse(state.isValid)
        XCTAssertNil(state.selectedCountry)
        XCTAssertNil(state.selectedNetwork)
        XCTAssertTrue(state.availableNetworks.isEmpty)
        XCTAssertNil(state.surchargeAmountRaw)
        XCTAssertNil(state.surchargeAmount)
        XCTAssertNil(state.binData)
    }

    func test_state_displayFields_matchesConfiguration() {
        let config = CardFormConfiguration(
            cardFields: [.cardNumber, .cvv],
            billingFields: [.email]
        )
        let state = PrimerCardFormState(configuration: config)

        XCTAssertEqual(state.displayFields.count, 3)
    }

    func test_state_hasError_returnsTrueForExistingError() {
        let state = PrimerCardFormState(
            fieldErrors: [FieldError(fieldType: .cardNumber, message: "Invalid")]
        )

        XCTAssertTrue(state.hasError(for: .cardNumber))
        XCTAssertFalse(state.hasError(for: .cvv))
    }

    func test_state_errorMessage_returnsMessageForField() {
        let state = PrimerCardFormState(
            fieldErrors: [FieldError(fieldType: .cardNumber, message: "Card number is invalid")]
        )

        XCTAssertEqual(state.errorMessage(for: .cardNumber), "Card number is invalid")
        XCTAssertNil(state.errorMessage(for: .cvv))
    }

    func test_state_setError_addsNewError() {
        // Given
        var state = PrimerCardFormState()

        // When
        state.setError("Required", for: .cardNumber, errorCode: "E001")

        // Then
        XCTAssertEqual(state.fieldErrors.count, 1)
        XCTAssertEqual(state.fieldErrors.first?.fieldType, .cardNumber)
        XCTAssertEqual(state.fieldErrors.first?.message, "Required")
        XCTAssertEqual(state.fieldErrors.first?.errorCode, "E001")
    }

    func test_state_setError_replacesExistingErrorForSameField() {
        // Given
        var state = PrimerCardFormState(
            fieldErrors: [FieldError(fieldType: .cardNumber, message: "Old error")]
        )

        // When
        state.setError("New error", for: .cardNumber)

        // Then
        XCTAssertEqual(state.fieldErrors.count, 1)
        XCTAssertEqual(state.errorMessage(for: .cardNumber), "New error")
    }

    func test_state_clearError_removesErrorForField() {
        // Given
        var state = PrimerCardFormState(
            fieldErrors: [
                FieldError(fieldType: .cardNumber, message: "Invalid"),
                FieldError(fieldType: .cvv, message: "Required"),
            ]
        )

        // When
        state.clearError(for: .cardNumber)

        // Then
        XCTAssertEqual(state.fieldErrors.count, 1)
        XCTAssertFalse(state.hasError(for: .cardNumber))
        XCTAssertTrue(state.hasError(for: .cvv))
    }

    func test_state_clearError_noOpForNonExistentField() {
        // Given
        var state = PrimerCardFormState()

        // When
        state.clearError(for: .cardNumber)

        // Then
        XCTAssertTrue(state.fieldErrors.isEmpty)
    }

    // MARK: - PCI Redaction Tests

    func test_maskedPAN_keepsBinAndLast4_forFullPAN() {
        XCTAssertEqual(PrimerCardFormState.maskedPAN("4242 4242 4242 4242"), "424242••••••4242")
    }

    func test_maskedPAN_handlesAmex15Digits() {
        XCTAssertEqual(PrimerCardFormState.maskedPAN("3782 822463 10005"), "378282•••••0005")
    }

    func test_maskedPAN_emptyInput_returnsEmpty() {
        XCTAssertEqual(PrimerCardFormState.maskedPAN(""), "")
    }

    func test_maskedPAN_invalidLuhn_returnsEmpty() {
        XCTAssertEqual(PrimerCardFormState.maskedPAN(TestData.CardNumbers.invalidLuhn), "")
    }

    func test_maskedPAN_19DigitPAN_masksOnlyWhenComplete() {
        let pan = "4242424242424240000"
        for length in 1 ..< pan.count {
            XCTAssertEqual(PrimerCardFormState.maskedPAN(String(pan.prefix(length))), "", "length \(length)")
        }
        XCTAssertEqual(PrimerCardFormState.maskedPAN(pan), "424242•••••••••0000")
    }

    func test_redactedForMerchant_masksPANAndClearsCVV_preservingOtherFields() {
        // Given
        let state = PrimerCardFormState(
            data: FormData([
                .cardNumber: "4242 4242 4242 4242",
                .cvv: "123",
                .expiryDate: "12/30",
                .cardholderName: "Jane Doe",
                .postalCode: "SW1A 1AA",
            ]),
            isValid: true,
            selectedCountry: PrimerCountry(code: "GB", name: "United Kingdom")
        )

        // When
        let redacted = state.redactedForMerchant()

        // Then — PCI fields masked
        XCTAssertEqual(redacted.data[.cardNumber], "424242••••••4242")
        XCTAssertEqual(redacted.data[.cvv], "")
        // Non-PCI fields preserved
        XCTAssertEqual(redacted.data[.expiryDate], "12/30")
        XCTAssertEqual(redacted.data[.cardholderName], "Jane Doe")
        XCTAssertEqual(redacted.data[.postalCode], "SW1A 1AA")
        XCTAssertTrue(redacted.isValid)
        XCTAssertEqual(redacted.selectedCountry?.code, "GB")
        // Original is left untouched (value semantics)
        XCTAssertEqual(state.data[.cardNumber], "4242 4242 4242 4242")
        XCTAssertEqual(state.data[.cvv], "123")
    }

    func test_redactedForMerchant_emptyForm_yieldsEmptyPCIFields() {
        let redacted = PrimerCardFormState().redactedForMerchant()

        XCTAssertEqual(redacted.data[.cardNumber], "")
        XCTAssertEqual(redacted.data[.cvv], "")
    }

    // MARK: - BIN Data Equality

    func test_equality_sameBinDataValuesInNewInstances_isEqual() {
        XCTAssertEqual(state(preferred: visa()), state(preferred: visa()))
    }

    func test_equality_issuerOnlyBinDataChange_isNotEqual() {
        XCTAssertNotEqual(state(preferred: visa(issuerName: "Bank A")), state(preferred: visa(issuerName: "Bank B")))
    }

    func test_equality_anyNetworkFieldChange_isNotEqual() {
        let variants = [
            PrimerCardNetwork(displayName: "VISA", network: .visa),
            PrimerCardNetwork(displayName: "Visa", network: .masterCard),
            visa(issuerCountryCode: "FR"),
            visa(issuerName: "Bank"),
            visa(accountFundingType: "DEBIT"),
            visa(prepaidReloadableIndicator: "RELOADABLE"),
            visa(productUsageType: "CONSUMER"),
            visa(productCode: "A"),
            visa(productName: "Classic"),
            visa(issuerCurrencyCode: "EUR"),
            visa(regionalRestriction: "NONE"),
            visa(accountNumberType: "PAN"),
        ]

        for (index, network) in variants.enumerated() {
            XCTAssertNotEqual(state(preferred: visa()), state(preferred: network), "variant \(index)")
            XCTAssertNotEqual(state(alternatives: [visa()]), state(alternatives: [network]), "alternative variant \(index)")
        }
    }

    func test_equality_binDataFirstDigitsChange_isNotEqual() {
        XCTAssertNotEqual(state(preferred: visa(), firstDigits: "42424242"), state(preferred: visa(), firstDigits: "41111111"))
    }

    func test_equality_binDataAlternativesChange_isNotEqual() {
        let cartesBancaires = PrimerCardNetwork(network: .cartesBancaires)

        XCTAssertNotEqual(state(preferred: visa()), state(preferred: visa(), alternatives: [cartesBancaires]))
    }

    func test_equality_networkMovedFromAlternativesToPreferred_isNotEqual() {
        XCTAssertNotEqual(state(alternatives: [visa()]), state(preferred: visa()))
    }

    private func visa(
        issuerCountryCode: String? = nil,
        issuerName: String? = nil,
        accountFundingType: String? = nil,
        prepaidReloadableIndicator: String? = nil,
        productUsageType: String? = nil,
        productCode: String? = nil,
        productName: String? = nil,
        issuerCurrencyCode: String? = nil,
        regionalRestriction: String? = nil,
        accountNumberType: String? = nil
    ) -> PrimerCardNetwork {
        PrimerCardNetwork(
            displayName: "Visa",
            network: .visa,
            issuerCountryCode: issuerCountryCode,
            issuerName: issuerName,
            accountFundingType: accountFundingType,
            prepaidReloadableIndicator: prepaidReloadableIndicator,
            productUsageType: productUsageType,
            productCode: productCode,
            productName: productName,
            issuerCurrencyCode: issuerCurrencyCode,
            regionalRestriction: regionalRestriction,
            accountNumberType: accountNumberType
        )
    }

    private func state(
        preferred: PrimerCardNetwork? = nil,
        alternatives: [PrimerCardNetwork] = [],
        firstDigits: String? = "42424242"
    ) -> PrimerCardFormState {
        PrimerCardFormState(
            binData: PrimerBinData(preferred: preferred, alternatives: alternatives, status: .complete, firstDigits: firstDigits)
        )
    }
}
