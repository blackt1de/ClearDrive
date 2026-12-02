//
//  VINAsk.swift
//  ClearDrive
//
//  When one character looks like another: the two of them, large, with a needle at the one it
//  stands as. Nothing changes until the person chooses.
//

import SwiftUI

/// One character that may be another.
nonisolated struct VINQuestion: Hashable, Sendable, Identifiable {
    let index: Int
    let read: Character
    let maybe: Character
    var id: Int { index }
    var position: Int { index + 1 }

    /// What to ask about now, first character first. Empty when there is nothing to choose between.
    static func all(_ status: VINRules.Status) -> [VINQuestion] {
        switch status {
        case .badCharacters(let issues):
            issues.compactMap { issue in issue.probably.map { VINQuestion(index: issue.index, read: issue.found, maybe: $0) } }
        case .checkDigitMismatch(_, _, let alternatives):
            alternatives.prefix(3).map { VINQuestion(index: $0.index, read: $0.from, maybe: $0.to) }
        default: []
        }
    }

    /// A character by name, so O and 0 are told apart when read aloud.
    static func name(_ character: Character) -> String { character.isNumber ? "the number \(character)" : "the letter \(character)" }
}

struct VINAsk: View {
    let question: VINQuestion
    let why: String
    let change: () -> Void

    @State private var place = 0.25
    @State private var isChanging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Prose("Is this a \(String(question.maybe))?", .verdict)
                .foregroundStyle(Palette.ink)
                .accessibilityLabel("Is this \(VINQuestion.name(question.maybe))?")
                .accessibilityAddTraits(.isHeader)
            Prose(why).foregroundStyle(Palette.subtext).padding(.top, 4)
            HStack(spacing: 0) {
                glyph(question.read, "As read", isOn: place < 0.5)
                Button(action: choose) { glyph(question.maybe, "May be", isOn: place > 0.5) }
                    .buttonStyle(PressStyle(feedback: nil))
            }
            .accessibilityHidden(true)
            .padding(.top, 18)
            PlaceBar(place: place)
                .padding(.bottom, 20)
            Button("Change it to \(String(question.maybe))", action: choose)
                .buttonStyle(MainButtonStyle())
                .accessibilityLabel("Change character \(question.position) to \(VINQuestion.name(question.maybe))")
                .accessibilityIdentifier("vin.change")
        }
        .id(question)
        .transition(reduceMotion ? .opacity : .words)
    }

    private func glyph(_ character: Character, _ label: String, isOn: Bool) -> some View {
        VStack(spacing: 2) {
            Text(String(character))
                .font(.system(size: 84, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(isOn ? Palette.ink : Palette.subtext)
                .scaleEffect(isOn && !reduceMotion ? 1.06 : 0.94)
            Prose(label, .label).foregroundStyle(Palette.subtext)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
    }

    private func choose() {
        guard !isChanging else { return }
        isChanging = true
        Feedback.play(.detent)
        withAnimation(Motion.calm(Motion.needle, reduceMotion)) { place = 0.75 }
        Task {
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 120 : 380))
            isChanging = false
            change()
        }
    }
}
