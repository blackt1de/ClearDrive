//
//  Verdict.swift
//  ClearDrive
//
//  The verdict in words, what to do about it, and the plain answer.
//

import SwiftUI

/// The verdict's name. It goes into the bar as the page scrolls, and is the one spoken verdict.
struct VerdictTitle: View {
    let result: ScanResult
    let metrics: HeroMetrics
    @Environment(\.isCentered) private var isCentered
    @Environment(\.readingWidth) private var readingWidth
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let size = Face.verdict.size(for: result.safetyRating.title, lineWidth: readingWidth, typeSize: typeSize)
        Text(result.safetyRating.title)
            .font(Face.verdict.font(size: size))
            .tracking(Face.verdict.tracking(size: size))
            .foregroundStyle(Palette.ink)
            .lineLimit(metrics.isLargeText ? nil : 1)
            .minimumScaleFactor(metrics.isLargeText ? 1 : 0.6)
            .fixedSize(horizontal: false, vertical: true)
            .visualEffect { [metrics] content, proxy in
                let place = metrics.title(top: proxy.frame(in: .named(ResultSpace.page)).minY, size: size)
                return content
                    .scaleEffect(place.scale, anchor: .topLeading)
                    .offset(place.offset)
            }
            .padding(.horizontal, Measure.margin)
            .padding(.top, HeroMetrics.wordsGap)
            .frame(maxWidth: .infinity, alignment: isCentered ? .center : .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(result.spokenVerdict)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("results.verdict")
    }
}

/// Under the verdict: the next step, once, then the plain answer.
struct VerdictWords: View {
    let result: ScanResult
    @State private var showsWholeStep = false
    @State private var showsWholeSummary = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if result.safetyRating == .insufficientData {
                Prose(ScanResult.noVerdictNote)
                Prose(ScanResult.notAllClearNote, .label).foregroundStyle(Palette.subtext)
                nextStep
            } else {
                nextStep
                summary
            }
            notes
        }
        .foregroundStyle(Palette.ink)
        .padding(.top, 4)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var stepBlocks: [ReportText.Block] { ReportText.parse(result.urgency) }

    /// As sent. A long one opens in place.
    @ViewBuilder
    private var nextStep: some View {
        let isLong = result.nextStepIsLong
        if !stepBlocks.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(stepBlocks.enumerated()), id: \.offset) { _, block in
                    Prose(block.text).lineLimit(isLong && !showsWholeStep ? 3 : nil)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(stepBlocks.map(\.text).joined(separator: "\n"))
            .accessibilityIdentifier("results.nextStep")
            if isLong, !showsWholeStep {
                LinkButton("Read all of it", .label) { withAnimation(Motion.unfold) { showsWholeStep = true } }
                    .padding(.vertical, -10)
                    .accessibilityIdentifier("results.readStep")
            }
        }
    }

    @ViewBuilder
    private var summary: some View {
        let blocks = result.plainSummary
        // With no next step the answer takes its place.
        let face: Face = stepBlocks.isEmpty ? .body : .label
        let color = stepBlocks.isEmpty ? Palette.ink : Palette.subtext
        let isWhole = result.summaryIsWhole || showsWholeSummary
        if !blocks.isEmpty {
            ForEach(Array((isWhole ? blocks : Array(blocks.prefix(1))).enumerated()), id: \.offset) { _, block in
                Prose(block.text, face)
                    .lineLimit(isWhole ? nil : 4)
                    .foregroundStyle(color)
                    .accessibilityLabel(block.text)
            }
            if !isWhole {
                LinkButton("Read all of it", .label) { withAnimation(Motion.unfold) { showsWholeSummary = true } }
                    .padding(.vertical, -10)
                    .accessibilityIdentifier("results.readSummary")
            }
        } else if let meaning = result.safetyMeaning, !meaning.isEmpty, stepBlocks.isEmpty {
            Prose(meaning)
        } else if !result.codes.isEmpty {
            CodeList(result: result)
        }
    }

    @ViewBuilder
    private var notes: some View {
        if result.safetyRating == .safe || result.isSynthetic {
            VStack(alignment: .leading, spacing: 4) {
                if result.safetyRating == .safe {
                    Prose("Checked \(result.timestamp.formatted(date: .abbreviated, time: .shortened))", .label)
                }
                if result.isSynthetic {
                    Prose("Test scenario. Synthetic data, not a real vehicle scan.", .label)
                }
            }
            .foregroundStyle(Palette.subtext)
        }
    }
}

struct ReportFooter: View {
    let result: ScanResult

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Hairline().padding(.bottom, 10)
            Prose("Not a substitute for inspection by a qualified mechanic.", .label)
            Prose("Scanned \(result.timestamp.formatted(date: .abbreviated, time: .shortened))", .label)
            if let scanId = result.scanId { Prose("Scan \(String(scanId))", .label) }
            if !result.dataSources.isEmpty {
                Prose("Sources: \(result.dataSources.joined(separator: ", "))", .label)
            }
        }
        .foregroundStyle(Palette.subtext)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Codes with their definitions.
struct CodeList: View {
    let result: ScanResult
    /// Adds where each definition comes from and how well it is known.
    var showsSources = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.readingWidth) private var readingWidth
    @ScaledMetric(relativeTo: .body) private var codeWidth: CGFloat = 64

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(result.codes) { code in
                let isLarge = typeSize.isAccessibilitySize
                let layout = isLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                                     : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
                layout {
                    Prose(code.code, .strong)
                        .monospacedDigit()
                        .speechSpellsOutCharacters()
                        .frame(minWidth: isLarge ? nil : codeWidth, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        Prose(result.codeDescription(code))
                        if showsSources, let definition = result.definition(for: code) {
                            Prose("\(definition.tierLabel) · \(Reading.text(definition.source))", .label)
                                .foregroundStyle(Palette.subtext)
                            if let caveat = definition.caveat, !caveat.isEmpty {
                                Prose(caveat, .label).foregroundStyle(Palette.subtext)
                            }
                        }
                    }
                    .environment(\.readingWidth, isLarge ? readingWidth : max(0, readingWidth - codeWidth - 10))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}
