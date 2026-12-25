# Accessibility conventions

The rules in `.claude/rules/accessibility.md` apply to the CheckoutComponents Swift code under `Sources/PrimerSDK/Classes/CheckoutComponents/`.

## Rules

### AX1: Identifiers come from the registry

Why: The identifiers are meant to stay stable for UI automation. `AccessibilityIdentifiersContractTests` pins every registry constant and builder shape, and the Danger check in `Dangerfile.swift` warns about a registry member that no CheckoutComponents file references. A literal in a view is outside both checks.

### AX2: Identify the text field inside a field container

Why: The identified container carries the label and value, but a UI test that types text needs the editable `UITextField` itself. Building the inner identifier from the container's identifier keeps the two in step. `AccessibilityIdentifiersContractTests` pins the `_input` suffix that `inputField(within:)` adds.

```swift
// Follow
textField.accessibilityIdentifier = AccessibilityIdentifiers.inputField(within: AccessibilityIdentifiers.CardForm.expiryField)

// Avoid: the same identifier as the container
textField.accessibilityIdentifier = AccessibilityIdentifiers.CardForm.expiryField
```

### AX3: Labels and hints are localized strings

Why: VoiceOver reads labels and hints aloud, so a literal is read in English to every shopper. `CheckoutComponentsStrings` members are `NSLocalizedString` entries in the `CheckoutComponentsStrings` table. On each pull request, `Scripts/check_translations.py` checks that the keys the change adds or edits exist in every locale, and a literal is outside that check.

```swift
// Follow
label: label ?? CheckoutComponentsStrings.otpLabel,

// Avoid
label: label ?? "OTP Code",
```

### AX4: Tag accessibility debug logs

Why: A shared tag lets a developer filter the console down to the accessibility events, such as VoiceOver announcements, when debugging a flow.
