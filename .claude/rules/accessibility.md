---
paths:
  - "Sources/PrimerSDK/Classes/CheckoutComponents/**/*.swift"
---

# Accessibility rules

These rules apply to the CheckoutComponents code under `Sources/PrimerSDK/Classes/CheckoutComponents/`.

- **AX1** Declare every CheckoutComponents accessibility identifier as a member of the `AccessibilityIdentifiers` registry and reference that member at the call site. Never write an identifier string literal in a view.
- **AX2** Set the editable `UITextField` inside an identified CheckoutComponents field container to `AccessibilityIdentifiers.inputField(within:)` of the container's identifier, so UI tests can address the control directly.
- **AX3** Take every CheckoutComponents accessibility label and hint from a localized `CheckoutComponentsStrings` member, never from a string literal.
- **AX4** Prefix every CheckoutComponents accessibility debug log message with `[A11Y]`, as in `logger.debug(message: "[A11Y] ...")`.

## Preferences

Conventions from code review that need judgment. Follow them when you write or change code. A reviewer may ask for them. No automated gate depends on them.

- Format an identifier as `primer_checkout_components_{screen}_{component}_{element}` in snake_case. Shared chrome in the `Common` namespace (back, close, edit, done, delete, cancel, loading) omits the screen segment.
- Give a dynamic identifier builder only parameters from a bounded, code-controlled domain, such as a payment-method type, a card network or a country code.
- When you rename an identifier, update `AccessibilityIdentifiersContractTests`, and the end-to-end page objects and convention doc that use the identifier, together.
- Never localize an accessibility identifier.
- Name accessibility string keys with the `accessibility_` prefix, and their Swift constants as `a11y` members of `CheckoutComponentsStrings`.
- Use `PrimerFont` methods for text, so it scales with Dynamic Type.
