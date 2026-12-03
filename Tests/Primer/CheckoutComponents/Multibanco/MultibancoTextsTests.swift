//
//  MultibancoTextsTests.swift
//
//  Copyright © 2026 Primer API Ltd. All rights reserved. 
//  Licensed under the MIT License. See LICENSE file in the project root for full license information.

@_spi(PrimerInternal) import PrimerResources
import XCTest

/// The confirm step and the voucher show the Web texts and translations.
final class MultibancoTextsTests: XCTestCase {

    func test_english_usesTheWebTexts() throws {
        XCTAssertEqual(try texts("en"), [
            "Pay with Multibanco",
            "1. Payment details for a Multibanco Reference will be created.",
            "2. Go to a Multibanco ATM or login to your home banking app, then select “Pay for Services”.",
            "3. Enter the Entity, Reference and Amount.",
            "Show payment details",
            "Please make the payment at a Multibanco ATM, or through your home banking app.",
            "Entity",
            "Reference",
            "Amount",
            "Expires %@"
        ])
    }

    func test_portuguese_usesTheWebTranslations() throws {
        XCTAssertEqual(try texts("pt"), [
            "Pague com Multibanco",
            "1. Será criada uma Referência Multibanco para pagamento.",
            "2. Vá a um Caixa Automático Multibanco ou aceda ao seu Homebanking app, e então procure por “Pagamento de Serviços”.",
            "3. Introduza a Entidade, a Referência e o Montante.",
            "Mostrar detalhes do pagamento",
            "Pague em um Caixa Automático Multibanco, ou em seu Homebanking app.",
            "Entidade",
            "Referência",
            "Montante",
            "Válido até %@"
        ])
    }

    private func texts(_ language: String) throws -> [String] {
        let path = try XCTUnwrap(Bundle.primerResources.path(forResource: language, ofType: "lproj"))
        let bundle = try XCTUnwrap(Bundle(path: path))
        return [
            "title", "step_1", "step_2", "step_3", "confirm_button",
            "voucher_instructions", "voucher_entity", "voucher_reference", "voucher_amount", "voucher_expires"
        ]
        .map { bundle.localizedString(forKey: "primer_multibanco_\($0)", value: "missing", table: "CheckoutComponentsStrings") }
    }
}
