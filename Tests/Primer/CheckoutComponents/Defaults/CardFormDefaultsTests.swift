//
//  CardFormDefaultsTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) @testable import PrimerCore
@_spi(PrimerInternal) @testable import PrimerFoundation
@testable import PrimerSDK
import SwiftUI
import XCTest

@available(iOS 15.0, *)
@MainActor
final class CardFormDefaultsTests: XCTestCase {

  private func makeSession(
    formConfiguration: CardFormConfiguration = .default,
    availableNetworks: [CardNetwork] = []
  ) -> PrimerCardFormSession {
    PrimerCardFormSession(
      scope: MockCardFormScope(
        availableNetworks: availableNetworks,
        formConfiguration: formConfiguration,
        enableLogging: false
      )
    )
  }

  // MARK: - Section helpers return concrete types

  func test_cardDetails_returnsCardDetailsContent_boundToSession() {
    let session = makeSession()
    let content = CardFormDefaults.cardDetails(session)
    XCTAssertTrue(content.session === session)
  }

  func test_billingAddress_returnsBillingAddressContent_boundToSession() {
    let session = makeSession()
    let content: BillingAddressContent = CardFormDefaults.billingAddress(session)
    XCTAssertTrue(content.session === session)
  }

  func test_submitButton_returnsCardSubmitButton_boundToSession() {
    let session = makeSession()
    let content: CardSubmitButton = CardFormDefaults.submitButton(session)
    XCTAssertTrue(content.session === session)
  }

  // MARK: - Field helpers map to the correct PrimerInputElementType

  func test_cardNumber_mapsToCardNumberField() {
    XCTAssertEqual(CardFormDefaults.cardNumber(makeSession()).field, .cardNumber)
  }

  func test_expiryDate_mapsToExpiryDateField() {
    XCTAssertEqual(CardFormDefaults.expiryDate(makeSession()).field, .expiryDate)
  }

  func test_cvv_mapsToCvvField() {
    XCTAssertEqual(CardFormDefaults.cvv(makeSession()).field, .cvv)
  }

  func test_cardholderName_mapsToCardholderNameField() {
    XCTAssertEqual(CardFormDefaults.cardholderName(makeSession()).field, .cardholderName)
  }

  func test_countryCode_mapsToCountryCodeField() {
    XCTAssertEqual(CardFormDefaults.countryCode(makeSession()).field, .countryCode)
  }

  func test_firstName_mapsToFirstNameField() {
    XCTAssertEqual(CardFormDefaults.firstName(makeSession()).field, .firstName)
  }

  func test_lastName_mapsToLastNameField() {
    XCTAssertEqual(CardFormDefaults.lastName(makeSession()).field, .lastName)
  }

  func test_addressLine1_mapsToAddressLine1Field() {
    XCTAssertEqual(CardFormDefaults.addressLine1(makeSession()).field, .addressLine1)
  }

  func test_addressLine2_mapsToAddressLine2Field() {
    XCTAssertEqual(CardFormDefaults.addressLine2(makeSession()).field, .addressLine2)
  }

  func test_city_mapsToCityField() {
    XCTAssertEqual(CardFormDefaults.city(makeSession()).field, .city)
  }

  func test_state_mapsToStateField() {
    XCTAssertEqual(CardFormDefaults.state(makeSession()).field, .state)
  }

  func test_postalCode_mapsToPostalCodeField() {
    XCTAssertEqual(CardFormDefaults.postalCode(makeSession()).field, .postalCode)
  }

  func test_cardNetwork_returnsCardNetworkFieldContent_boundToSession() {
    let session = makeSession()
    let content: CardNetworkFieldContent = CardFormDefaults.cardNetwork(session)
    XCTAssertTrue(content.session === session)
  }

  // MARK: - Submit button follows the theme

  private let brand: [UInt8] = [255, 0, 0]
  private let onBrand: [UInt8] = [0, 255, 0]

  func test_submitButton_drawsTheBrandFill_onBrandLabel_andRadius() throws {
    let bitmap = try renderSubmitButton(isValid: true, isLoading: false)

    XCTAssertGreaterThan(bitmap.count(of: brand), bitmap.pixelCount / 2)
    XCTAssertGreaterThan(bitmap.count(of: onBrand), 0)
    XCTAssertFalse(bitmap.matches(brand, at: 0), "the corner is rounded")
  }

  func test_submitButton_keepsTheBrandFill_whileLoading() throws {
    let bitmap = try renderSubmitButton(isValid: true, isLoading: true)

    XCTAssertGreaterThan(bitmap.count(of: brand), bitmap.pixelCount / 2)
  }

  func test_submitButton_dropsTheBrandFill_whenTheFormIsInvalid() throws {
    XCTAssertEqual(try renderSubmitButton(isValid: false, isLoading: false).count(of: brand), 0)
  }

  private func renderSubmitButton(isValid: Bool, isLoading: Bool) throws -> Bitmap {
    guard #available(iOS 16.0, *) else { throw XCTSkip("ImageRenderer needs iOS 16") }
    let tokens = try DesignTokensManager.makeTokens(for: .light)
    tokens.primerColorBrand = Color(red: 1, green: 0, blue: 0)
    tokens.primerColorOnBrand = Color(red: 0, green: 1, blue: 0)
    tokens.primerRadiusMedium = 20
    let session = PrimerCardFormSession(
      scope: MockCardFormScope(isLoading: isLoading, isValid: isValid, enableLogging: false)
    )
    let renderer = ImageRenderer(
      content: CardFormDefaults.submitButton(session).frame(width: 300).environment(\.designTokens, tokens)
    )
    renderer.scale = 2
    return try Bitmap(XCTUnwrap(renderer.cgImage))
  }
}

/// An sRGB copy of a rendered image, to read its colors.
private struct Bitmap {
  let pixelCount: Int
  private let bytes: [UInt8]

  init(_ image: CGImage) {
    pixelCount = image.width * image.height
    var bytes = [UInt8](repeating: 0, count: pixelCount * 4)
    bytes.withUnsafeMutableBytes {
      CGContext(
        data: $0.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
        bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    self.bytes = bytes
  }

  /// Compares the color without its opacity, because a disabled button is drawn dimmed.
  func matches(_ rgb: [UInt8], at pixel: Int) -> Bool {
    let alpha = Int(bytes[pixel * 4 + 3])
    return alpha > 0 && (0 ..< 3).allSatisfy { abs(Int(bytes[pixel * 4 + $0]) * 255 / alpha - Int(rgb[$0])) < 8 }
  }

  func count(of rgb: [UInt8]) -> Int {
    (0 ..< pixelCount).filter { matches(rgb, at: $0) }.count
  }
}
