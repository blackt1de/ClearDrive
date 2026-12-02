//
//  FollowUpView.swift
//  ClearDrive
//

import SwiftUI

/// Questions about this scan.
struct FollowUpView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var apiClient: APIClient
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.foldGap) private var fold
    let result: ScanResult
    let photo: VehiclePhoto.Phase
    @Binding var messages: [ChatMessage]

    @State private var isBeside = false
    @State private var question = ""
    @State private var isAsking = false
    @State private var failedQuestion: (text: String, isHuman: Bool)?
    @FocusState private var isFocused: Bool

    private var trimmed: String { question.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A clear scan has nothing to price, buy or fix.
    private var suggestions: [(title: String, question: String)] {
        let driving = ("Can I keep driving?", "Can I drive to work tomorrow?")
        guard !result.serviceLeads || result.safetyRating != .safe else { return [driving] }
        return [("What will it cost?", "How much will this repair cost?"),
                driving,
                ("Which parts might it need?", "What parts might need replacing?"),
                ("Can I fix it myself?", "Can I fix this myself?")]
    }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let plan = WidePlan(proxy, isLargeText: typeSize.isAccessibilitySize, foldGap: fold)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Prose("Ask a question", .name)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.bottom, 14)
                        conversation
                        if !isAsking { suggested }
                    }
                    .padding(.horizontal, Measure.margin)
                    .padding(.top, 12)
                    .padding(.bottom, Measure.section)
                    .frame(width: plan.column, alignment: .leading)
                    .modifier(WordsSide(plan: plan))
                }
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .safeAreaInset(edge: .bottom) { composer.modifier(WordsSide(plan: plan)).background(Palette.surface) }
                .environment(\.readingWidth, plan.column - Measure.margin * 2)
                .background(alignment: .topLeading) {
                    if plan.kind == .beside {
                        ResultFigure(result: result, photo: photo)
                            .padding(.horizontal, Measure.margin)
                            .frame(width: plan.primary.width)
                            .padding(.top, max(12, plan.size.height * 0.12))
                    }
                }
            }
            .foregroundStyle(Palette.ink)
            .background(Palette.surface.ignoresSafeArea())
            .navigationTitle("Ask a question")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { SampleTag() }.sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .principal) {
                    SmallHero(rating: result.safetyRating, photo: photo, make: result.vehicle.make, width: 54)
                        .opacity(isBeside ? 0 : 1)
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.foregroundStyle(Palette.ink) }
                    .sharedBackgroundVisibility(.hidden)
            }
        }
        .onGeometryChange(for: Bool.self) { [isLarge = typeSize.isAccessibilitySize] in WidePlan($0, isLargeText: isLarge).kind == .beside } action: { isBeside = $0 }
        .tint(Palette.ink)
        .presentationSizing(.page)
    }

    private var suggested: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(suggestions, id: \.title) { title, text in
                Hairline()
                LinkButton(title) { send(text, isHuman: false) }
            }
            Hairline()
        }
        .padding(.top, messages.isEmpty ? 0 : 10)
    }

    @ViewBuilder
    private var conversation: some View {
        ForEach(messages) { message in
            VStack(alignment: .leading, spacing: 6) {
                if message.role == .user { Hairline().padding(.bottom, 8) }
                SubHeading(message.role == .user ? "You asked" : "ClearDrive")
                ReportLines(blocks: ReportText.parse(message.content), face: message.role == .user ? .strong : .body)
            }
            .padding(.bottom, 16)
            .accessibilityElement(children: .combine)
        }
        if isAsking {
            HStack(spacing: 8) {
                ProgressView().tint(Palette.subtext)
                Prose("Getting an answer").foregroundStyle(Palette.subtext)
            }
            .padding(.vertical, 12)
        }
        if let failedQuestion {
            VStack(alignment: .leading, spacing: 4) {
                Prose("Couldn't get an answer.")
                LinkButton("Try again") { send(failedQuestion.text, isHuman: failedQuestion.isHuman, isRetry: true) }
            }
            .padding(.vertical, 12)
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("", text: $question, prompt: Text("Your question").foregroundStyle(Palette.subtext), axis: .vertical)
                .foregroundStyle(Palette.ink)
                .tint(Palette.accent)
                .lineLimit(1...5)
                .focused($isFocused)
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity, minHeight: Measure.target, alignment: .leading)
                .spokenField("Your question", value: question, hint: "About this scan. Ask sends it to ClearDrive.")
                .accessibilityIdentifier("ask.field")
            Button {
                let text = trimmed
                question = ""
                send(text, isHuman: true)
            } label: {
                Text("Ask")
                    .font(.body.weight(.medium))
                    .foregroundStyle(trimmed.isEmpty || isAsking ? Palette.subtext : Palette.link)
                    .frame(minWidth: Measure.target, minHeight: Measure.target, alignment: .trailing)
                    .contentShape(.rect)
                    .animation(Motion.fade, value: trimmed.isEmpty)
            }
            .buttonStyle(PressStyle())
            .disabled(trimmed.isEmpty || isAsking)
            .accessibilityLabel("Send question")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        // One line to write on, lit while it is written on.
        .overlay(alignment: .top) {
            ZStack(alignment: .leading) {
                Hairline()
                Palette.accent.frame(height: 1).scaleEffect(x: isFocused ? 1 : 0, anchor: .leading).animation(Motion.fade, value: isFocused)
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, Measure.margin)
        .padding(.vertical, 8)
        .frame(maxWidth: Measure.column)
    }

    private func send(_ text: String, isHuman: Bool, isRetry: Bool = false) {
        guard !text.isEmpty, !isAsking else { return }
        failedQuestion = nil
        if !isRetry { messages.append(ChatMessage(role: .user, content: text)) }
        isAsking = true

        let context: [String: Any] = [
            "vehicle": result.vehicle.displayName,
            "codes": result.codes.map { $0.code },
            "safety_level": result.safetyRating.apiValue,
            "engine": result.engine ?? "",
            "transmission": result.transmission ?? "",
            "drive": result.drive ?? "",
            "summary": result.dontPanic ?? "",
            "likely_causes": result.likelyCauses ?? ""
        ]
        let history = messages.map { ["role": $0.role == .user ? "user" : "assistant", "content": $0.content] }

        Task {
            do {
                let answer = try await apiClient.askFollowUp(
                    question: text,
                    context: context,
                    history: history,
                    scanId: result.scanId,
                    isHumanGenerated: isHuman
                )
                messages.append(ChatMessage(role: .assistant, content: answer))
            } catch {
                failedQuestion = (text, isHuman)
            }
            isAsking = false
        }
    }
}
