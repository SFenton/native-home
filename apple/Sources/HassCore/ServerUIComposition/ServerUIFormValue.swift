import Foundation

// MARK: - Native field values

extension ServerUIFormValue {
    /// A text field.
    public static func text(_ key: String, _ label: String, _ value: String, required: Bool = false,
                            multiline: Bool = false, control: ServerUICompositionDocument.Form.Control? = nil) -> Self {
        .init(key: key, label: label, control: control ?? (multiline ? .multiline : .text),
              rule: .string(maxLength: 16_384), value: .string(value), required: required)
    }
    /// A switch field.
    public static func toggle(_ key: String, _ label: String, _ value: Bool) -> Self {
        .init(key: key, label: label, control: .toggle, rule: .boolean, value: .boolean(value))
    }
    /// A number field.
    public static func number(_ key: String, _ label: String, _ value: Double,
                              minimum: Double = 0, maximum: Double = 1_000_000, step: Double = 1,
                              control: ServerUICompositionDocument.Form.Control = .number) -> Self {
        .init(key: key, label: label, control: control,
              rule: .number(minimum: minimum, maximum: maximum, step: step), value: .number(value))
    }
    /// A choice field.
    public static func choice(_ key: String, _ label: String, _ value: String, _ options: [ServerUICompositionDocument.LocalField.Option],
                              control: ServerUICompositionDocument.Form.Control = .choice) -> Self {
        .init(key: key, label: label, control: control,
              rule: .choice(options: options.map { .init(id: $0.id, label: $0.label) }), value: .string(value))
    }
}
