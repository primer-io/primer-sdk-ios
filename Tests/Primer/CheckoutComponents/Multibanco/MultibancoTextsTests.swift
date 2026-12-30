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

    // Web ships these with a typo, English left in, or a label named differently in the step that asks for it.
    func test_webTranslationErrors_areFixed() throws {
        let fixed = [
            "sk": [
                "step_1": "1. Vytvoria sa platobné údaje pre Referencie Multibanco.",
                "step_3": "3. Zadajte entitu, referenciu a čiastku."
            ],
            "pl": ["step_3": "3. Wprowadź numer podmiotu, numer referencyjny i kwotę."],
            "da": ["step_2": "2. Gå til en Multibanco-automat eller log ind på din netbank-app og vælg \"Betal for tjenester\"."],
            "hu": ["step_3": "3. Adja meg az Entitást, a Referenciát és az Összeget."],
            "el": ["step_3": "3. Εισάγετε τον Οργανισμό, τον Κωδ. Αναφοράς και το Ποσόν."],
            "de": [
                "step_2": "2. Gehen Sie zu einem Multibanco-Geldautomaten oder loggen Sie sich in Ihre Homebanking-App ein "
                    + "und wählen Sie dann „Zahlung für Dienstleistungen“ aus."
            ],
            "ms": [
                "step_1": "1. Butiran pembayaran untuk Rujukan Multibanco akan dibuat.",
                "voucher_entity": "Entiti",
                "voucher_reference": "Rujukan"
            ],
            "ja": ["step_1": "1. Multibanco参照の支払い詳細が作成されます。"],
            "ko": ["voucher_entity": "기관"],
            "ru": ["voucher_entity": "Организация", "voucher_reference": "Назначение платежа"],
            "zh-HK": ["voucher_entity": "實體", "voucher_reference": "參考編號"],
            "zh-TW": ["voucher_entity": "實體", "voucher_reference": "參考編號"],
            "es-MX": ["voucher_instructions": "Por favor, realiza el pago en un cajero Multibanco, o mediante la aplicación de tu banco."]
        ]

        for (language, texts) in fixed {
            let bundle = try bundle(language)
            for (key, text) in texts {
                XCTAssertEqual(self.text(key, in: bundle), text, "\(language) \(key)")
            }
        }
    }

    private func texts(_ language: String) throws -> [String] {
        let bundle = try bundle(language)
        return [
            "title", "step_1", "step_2", "step_3", "confirm_button",
            "voucher_instructions", "voucher_entity", "voucher_reference", "voucher_amount", "voucher_expires"
        ]
        .map { text($0, in: bundle) }
    }

    private func bundle(_ language: String) throws -> Bundle {
        let path = try XCTUnwrap(Bundle.primerResources.path(forResource: language, ofType: "lproj"))
        return try XCTUnwrap(Bundle(path: path))
    }

    private func text(_ key: String, in bundle: Bundle) -> String {
        bundle.localizedString(forKey: "primer_multibanco_\(key)", value: "missing", table: "CheckoutComponentsStrings")
    }
}
