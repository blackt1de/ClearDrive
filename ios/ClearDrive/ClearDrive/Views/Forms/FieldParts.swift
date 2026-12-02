//
//  FieldParts.swift
//  ClearDrive
//
//  What every form is typed into, and the foot its main button stands on: pinned over the
//  keyboard, so neither is ever under it. While something is missing the button says what.
//

import SwiftUI

extension View {
    /// What VoiceOver says of a field: its name, what is in it and what it is for. Every field in
    /// the app says all three.
    func spokenField(_ label: String, value: String, empty: String = "Empty", hint: String) -> some View {
        accessibilityLabel(label)
            .accessibilityValue(value.isEmpty ? empty : value)
            .accessibilityHint(hint)
    }
}

/// The keyboard is up. Only a form asks.
struct KeyboardWatch: ViewModifier {
    @Binding var isUp: Bool

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                withAnimation(Motion.fade) { isUp = true }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                withAnimation(Motion.fade) { isUp = false }
            }
    }
}

enum Keyboard {
    @MainActor static func close() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }
}

/// The main button of a form and, over a keyboard that has no key for it, Done.
struct SheetFoot: View {
    let title: String
    var isValid = true
    /// What is missing, on the button until it is there.
    var missing = ""
    var ground = Palette.surface
    /// The page has the button itself, and this one is only there over the keyboard.
    var onlyTyping = false
    var identifier = "sheet.save"
    let action: () -> Void
    @State private var isTyping = false

    var body: some View {
        Group {
            if isTyping || !onlyTyping {
                HStack(spacing: 16) {
                    Button(action: action) { Text(isValid ? title : missing) }
                        .buttonStyle(FootButtonStyle())
                        .disabled(!isValid)
                        .accessibilityIdentifier(identifier)
                    if isTyping {
                        Button(action: Keyboard.close) {
                            Text("Done").font(.body)
                                .foregroundStyle(Palette.ink)
                                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                                .frame(minWidth: Measure.target, minHeight: Measure.target)
                                .contentShape(.rect)
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityHint("Closes the keyboard")
                        .accessibilityIdentifier("keyboard.done")
                    }
                }
                .padding(.horizontal, Measure.margin)
                .padding(.vertical, 10)
                .background {
                    ground.overlay(alignment: .top) { Hairline() }
                        // Over the keyboard it is a bar, however narrow its own column is.
                        .padding(.horizontal, isTyping ? -1_200 : 0)
                        .ignoresSafeArea()
                }
                .transition(.opacity)
            }
        }
        .modifier(KeyboardWatch(isUp: $isTyping))
    }
}

/// The main button, or its place with what is still missing written in it.
private struct FootButtonStyle: ButtonStyle {
    @ScaledMetric(relativeTo: .body) private var height = Measure.button
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: Measure.buttonRadius, style: .continuous)
        return configuration.label
            .font(.body.weight(.medium))
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.6)
            .foregroundStyle(isEnabled ? Palette.onFill : Palette.subtext)
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: min(height, 72))
            .background {
                if isEnabled { MainBar(isPressed: configuration.isPressed) } else { shape.fill(Palette.track) }
            }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .animation(Motion.press, value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in if pressed { Feedback.play(.press) } }
    }
}

/// A label on the left, what is typed on the right, and a line under it when it is wrong. Its
/// line lights while it is typed in.
struct FieldRow: View {
    let title: String
    let prompt: String
    @Binding var text: String
    var suffix: String?
    var message: String?
    var keyboard: UIKeyboardType = .default
    /// Said by VoiceOver in place of the title, and what it is for.
    var spoken: String?
    var hint: String?
    var identifier = ""
    var onEnd: () -> Void = {}
    @FocusState private var isFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                             : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 16))
        VStack(alignment: .leading, spacing: 0) {
            layout {
                Prose(title).foregroundStyle(Palette.ink).accessibilityHidden(true)
                    .layoutPriority(1)
                HStack(spacing: 6) {
                    TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Palette.subtext))
                        .focused($isFocused)
                        .keyboardType(keyboard)
                        .autocorrectionDisabled(keyboard != .default)
                        .multilineTextAlignment(isLarge ? .leading : .trailing)
                        .font(Face.body.font(size: Face.body.scaledSize(typeSize)))
                        .foregroundStyle(Palette.ink)
                        .tint(Palette.accent)
                        .monospacedDigit()
                        .frame(minHeight: Measure.target)
                        .spokenField(spoken ?? title, value: text, empty: prompt, hint: message ?? hint ?? prompt)
                        .accessibilityIdentifier(identifier)
                    if let suffix { Prose(suffix, .label).foregroundStyle(Palette.subtext).accessibilityHidden(true) }
                }
                .frame(maxWidth: .infinity, alignment: isLarge ? .leading : .trailing)
            }
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity, minHeight: Measure.target + 4, alignment: .leading)
            .contentShape(.rect)
            .onTapGesture { isFocused = true }
            if let message { FieldMessage(message) }
        }
        .overlay(alignment: .bottom) {
            LitLine(isOn: isFocused)
        }
        .onChange(of: isFocused) { _, focused in if !focused { onEnd() } }
    }
}

/// Words of any length, under their name.
struct NotesRow: View {
    let title: String
    var prompt = "Optional"
    var hint = "Optional"
    @Binding var text: String
    var message: String?
    @FocusState private var isFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Prose(title).foregroundStyle(Palette.ink).accessibilityHidden(true)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Palette.subtext), axis: .vertical)
                .focused($isFocused)
                .lineLimit(1...5)
                .font(Face.label.font(size: Face.label.scaledSize(typeSize)))
                .foregroundStyle(Palette.ink)
                .tint(Palette.accent)
                .frame(minHeight: Measure.target, alignment: .topLeading)
                .spokenField(title, value: text, empty: prompt, hint: message ?? hint)
            if let message { FieldMessage(message) }
        }
        .padding(.top, Measure.rowPadding)
        .frame(maxWidth: .infinity, minHeight: Measure.target, alignment: .leading)
        .contentShape(.rect)
        .onTapGesture { isFocused = true }
        .overlay(alignment: .bottom) {
            LitLine(isOn: isFocused)
        }
    }
}

/// A sheet that is typed into: the car still standing at the top or, where there is room, beside
/// the fields, its title and Cancel on one line, and its main button at the foot.
struct SheetPage<Content: View>: View {
    let title: String
    let vehicleName: String
    let car: SavedVehicle?
    /// How much of the hero's size the car is.
    var share: CGFloat = 0.8
    let foot: SheetFoot
    let content: Content
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ title: String, vehicleName: String, car: SavedVehicle?, share: CGFloat = 0.8, foot: SheetFoot, @ViewBuilder content: () -> Content) {
        self.title = title
        self.vehicleName = vehicleName
        self.car = car
        self.share = share
        self.foot = foot
        self.content = content()
    }

    var body: some View {
        NavigationStack {
            FormPage(title, surface: Palette.surface, light: car == nil ? 0.5 : 1, close: .cancel { dismiss() }, foot: AnyView(foot)) {
                VStack(alignment: .leading, spacing: 0) {
                    CarLine(vehicleName)
                    // At the largest text what is typed comes first: the car would push it under the button.
                    if let car, !typeSize.isAccessibilitySize {
                        FormCar(car: car, share: share)
                            .padding(.horizontal, -Measure.margin)
                            .padding(.top, 12)
                            .padding(.bottom, 14)
                    } else {
                        Color.clear.frame(height: 14)
                    }
                }
                VStack(alignment: .leading, spacing: 0) { content }
                // Two columns part after the car: the fields are never split.
                Color.clear.frame(height: 0)
            }
        }
        .sheetRoot()
        .appSheet()
    }
}
