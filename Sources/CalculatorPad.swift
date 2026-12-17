import UIKit

/// Shapr3D-style calculator keypad for dimension fields: digits, arithmetic,
/// parentheses, unit suffixes and "=" to work out the expression in place.
/// "ABC" switches the field to the system keyboard (for =variable bindings).
final class CalculatorPad: UIInputView, UIInputViewAudioFeedback {
    private weak var field: UITextField?
    var enableInputClicksWhenVisible: Bool { true }

    /// Give a text field the keypad.
    static func attach(to field: UITextField) {
        field.inputView = CalculatorPad(field: field)
        field.autocorrectionType = .no
        field.spellCheckingType = .no
    }

    private init(field: UITextField) {
        self.field = field
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: 264), inputViewStyle: .keyboard)
        allowsSelfSizing = true
        let unit = DocumentUnits.current.length.symbol
        let rows: [[String]] = [
            ["7", "8", "9", "÷", "⌫"],
            ["4", "5", "6", "×", "("],
            ["1", "2", "3", "−", ")"],
            ["0", ".", "=", "+", unit == "mm" ? "in" : "mm"],
            ["ABC", "±", "C", "Done"],
        ]
        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = 6
        grid.distribution = .fillEqually
        grid.translatesAutoresizingMaskIntoConstraints = false
        for row in rows {
            let line = UIStackView()
            line.spacing = 6
            line.distribution = .fillEqually
            for key in row { line.addArrangedSubview(button(key)) }
            grid.addArrangedSubview(line)
        }
        addSubview(grid)
        NSLayoutConstraint.activate([
            grid.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 8),
            grid.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -8),
            grid.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            grid.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -8),
            grid.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
            heightAnchor.constraint(equalToConstant: 264),
        ])
        grid.centerXAnchor.constraint(equalTo: centerXAnchor).isActive = true
    }
    required init?(coder: NSCoder) { nil }

    private func button(_ key: String) -> UIButton {
        var config = UIButton.Configuration.filled()
        let operators = "÷×−+()=±"
        let digit = key.count == 1 && (key.first!.isNumber || key == ".")
        config.baseBackgroundColor = key == "Done" ? .systemBlue : digit ? .systemBackground : operators.contains(key) ? .systemOrange.withAlphaComponent(0.18) : .systemGray4
        config.baseForegroundColor = key == "Done" ? .white : operators.contains(key) ? .systemOrange : .label
        config.cornerStyle = .medium
        var title = AttributedString(key == "⌫" ? "" : key)
        title.font = .systemFont(ofSize: digit ? 22 : 18, weight: digit ? .regular : .semibold)
        config.attributedTitle = title
        if key == "⌫" { config.image = UIImage(systemName: "delete.left") }
        let b = UIButton(configuration: config)
        b.accessibilityLabel = ["⌫": "Delete", "÷": "Divide", "×": "Multiply", "−": "Minus", "±": "Change sign", "C": "Clear"][key] ?? key
        b.addAction(UIAction { [weak self] _ in self?.press(key) }, for: .touchUpInside)
        return b
    }

    private func press(_ key: String) {
        guard let field else { return }
        UIDevice.current.playInputClick()
        switch key {
        case "⌫": field.deleteBackward()
        case "C": field.text = ""; field.sendActions(for: .editingChanged)
        case "ABC":
            field.inputView = nil
            field.keyboardType = .numbersAndPunctuation
            field.reloadInputViews()
        case "Done":
            if let result = evaluated(field.text ?? "") { field.text = result }
            field.sendActions(for: .editingDidEndOnExit)
            field.resignFirstResponder()
        case "=":
            if let result = evaluated(field.text ?? "") { field.text = result; field.sendActions(for: .editingChanged) }
        case "±":
            let t = field.text ?? ""
            field.text = t.hasPrefix("-") || t.hasPrefix("−") ? String(t.dropFirst()) : "-" + t
            field.sendActions(for: .editingChanged)
        case "mm", "in": field.insertText(" " + key)
        default: field.insertText(key)
        }
    }

    /// Work out arithmetic in place, keeping a trailing unit symbol.
    private func evaluated(_ text: String) -> String? {
        var body = text.trimmingCharacters(in: .whitespaces)
        guard !body.hasPrefix("=") else { return nil }
        var suffix = ""
        for u in DocumentUnits.Length.allCases.sorted(by: { $0.symbol.count > $1.symbol.count }) where body.lowercased().hasSuffix(u.symbol) {
            suffix = " " + u.symbol
            body = String(body.dropLast(u.symbol.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        guard Double(body) == nil, let v = DocumentUnits.parseNumber(body) else { return nil }
        return String(format: "%g", (v * 10000).rounded() / 10000) + suffix
    }
}
