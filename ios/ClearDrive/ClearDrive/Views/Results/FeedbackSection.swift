//
//  FeedbackSection.swift
//  ClearDrive
//

import SwiftUI

struct FeedbackSection: View {
    @EnvironmentObject private var apiClient: APIClient
    let scanId: Int

    @State private var isSubmitted = false
    @State private var isSubmitting = false
    @State private var failed = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            VStack(alignment: .leading, spacing: 4) {
                Prose("Was this diagnosis helpful?").accessibilityAddTraits(.isHeader)
                if isSubmitted {
                    Prose("Thanks for your feedback.", .label).foregroundStyle(Palette.subtext)
                } else {
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout(spacing: 24))
                    layout {
                        button("No", "bad")
                        button("Somewhat", "ok")
                        button("Yes", "good")
                    }
                    .disabled(isSubmitting)
                    if failed { Prose("Couldn't send your feedback. Try again.", .label) }
                }
            }
            .padding(.vertical, Measure.rowPadding)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func button(_ title: String, _ rating: String) -> some View {
        Button { submit(rating) } label: {
            Prose(title)
                .foregroundStyle(Palette.link)
                .frame(minWidth: Measure.target, minHeight: Measure.target, alignment: .leading)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }

    private func submit(_ rating: String) {
        isSubmitting = true
        failed = false
        Task {
            do {
                _ = try await apiClient.submitFeedback(scanId: scanId, rating: rating)
                withAnimation(Motion.fade) { isSubmitted = true }
            } catch {
                failed = true
            }
            isSubmitting = false
        }
    }
}
