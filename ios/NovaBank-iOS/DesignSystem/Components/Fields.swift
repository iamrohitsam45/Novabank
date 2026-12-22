import SwiftUI

/// Label, field and message stacked, so long labels and large text never clip.
struct FieldFrame<Content: View>: View {
    let label: LocalizedStringKey
    var error: String?
    var hint: LocalizedStringKey?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.weight(.medium)).foregroundStyle(Palette.secondaryText)
            content
                .padding(.horizontal, 14)
                .frame(minHeight: 50)
                .background(Palette.field, in: .rect(cornerRadius: Layout.controlRadius))
                .overlay { RoundedRectangle(cornerRadius: Layout.controlRadius).stroke(error == nil ? .clear : Palette.danger, lineWidth: 1.5) }
            if let error {
                Label { Text(verbatim: error) } icon: { Image(systemName: "exclamationmark.circle.fill") }
                    .font(.novaCaption).foregroundStyle(Palette.danger)
            } else if let hint {
                Text(hint).font(.novaCaption).foregroundStyle(Palette.secondaryText)
            }
        }
        .accessibilityElement(children: .contain)
    }
}

struct NovaTextField: View {
    let label: LocalizedStringKey
    @Binding var text: String
    var error: String?
    var hint: LocalizedStringKey?
    var keyboard = UIKeyboardType.default
    var contentType: UITextContentType?
    var capitalisation = TextInputAutocapitalization.never

    var body: some View {
        FieldFrame(label: label, error: error, hint: hint) {
            TextField("", text: $text)
                .keyboardType(keyboard)
                .textContentType(contentType)
                .textInputAutocapitalization(capitalisation)
                .autocorrectionDisabled()
                .accessibilityLabel(label)
        }
    }
}

struct NovaSecureField: View {
    let label: LocalizedStringKey
    @Binding var text: String
    var error: String?
    var hint: LocalizedStringKey?
    var contentType = UITextContentType.password
    @State private var isRevealed = false

    var body: some View {
        FieldFrame(label: label, error: error, hint: hint) {
            HStack {
                Group {
                    if isRevealed { TextField("", text: $text) } else { SecureField("", text: $text) }
                }
                .textContentType(contentType)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .privacySensitive()
                .accessibilityLabel(label)
                Button { isRevealed.toggle() } label: {
                    Image(systemName: isRevealed ? "eye.slash" : "eye").frame(minWidth: Layout.minimumTarget, minHeight: Layout.minimumTarget)
                }
                .accessibilityLabel(isRevealed ? "Hide password" : "Show password")
            }
        }
    }
}

struct AmountField: View {
    @Binding var text: String
    var error: String?
    var isDisabled = false

    var body: some View {
        FieldFrame(label: "Amount", error: error) {
            HStack(spacing: 6) {
                Text(verbatim: "₹").font(.novaTitle).foregroundStyle(Palette.secondaryText).accessibilityHidden(true)
                TextField("0", text: $text)
                    .font(.novaTitle.monospacedDigit())
                    .keyboardType(.decimalPad)
                    .disabled(isDisabled)
                    .accessibilityLabel("Amount in rupees")
                    .accessibilityIdentifier("amount")
            }
        }
    }
}

/// One real text field under drawn boxes, so paste and one-time-code AutoFill work.
struct OTPField: View {
    @Binding var code: String
    var length = 6
    var isSecure = false
    var label: LocalizedStringKey = "6-digit code"
    @FocusState private var isFocused: Bool

    var body: some View {
        ZStack {
            HStack(spacing: 8) {
                ForEach(0..<length, id: \.self) { index in
                    let digit = index < code.count ? String(Array(code)[index]) : ""
                    Text(verbatim: digit.isEmpty ? " " : isSecure ? "•" : digit)
                        .font(.novaTitle.monospacedDigit())
                        .minimumScaleFactor(0.5)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(Palette.field, in: .rect(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).stroke(isFocused && index == min(code.count, length - 1) ? Palette.blue : .clear, lineWidth: 2) }
                }
            }
            .accessibilityHidden(true)
            TextField("", text: $code)
                .keyboardType(.numberPad)
                .textContentType(isSecure ? nil : .oneTimeCode)
                .focused($isFocused)
                .foregroundStyle(.clear)
                .tint(.clear)
                .frame(maxWidth: .infinity, minHeight: 54)
                .contentShape(.rect)
                .accessibilityLabel(label)
                .accessibilityValue(Text("\(code.count) of \(length) digits entered"))
                .accessibilityIdentifier(isSecure ? "pin" : "otp")
        }
        .onAppear { isFocused = true }
        .onChange(of: code) { _, new in
            let digits = String(new.filter { $0.isASCII && $0.isNumber }.prefix(length))
            if digits != new { code = digits }
        }
    }
}
