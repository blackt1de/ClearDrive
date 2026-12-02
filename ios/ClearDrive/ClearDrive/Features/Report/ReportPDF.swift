//
//  ReportPDF.swift
//  ClearDrive
//
//  Draws report blocks into a tagged PDF with real, selectable text. Letter size, black on
//  white for the printer. A block that does not fit carries on to the next page. Every page
//  has "Page n of N" at the foot.
//

import CoreText
import UIKit

nonisolated enum ReportPDF {
    static let pageSize = CGSize(width: 612, height: 792)
    static let margin: CGFloat = 46
    static let footerHeight: CGFloat = 16

    private static let ink = UIColor(red: 0.07, green: 0.08, blue: 0.08, alpha: 1)
    private static let soft = UIColor(red: 0.30, green: 0.32, blue: 0.31, alpha: 1)
    private static let green = UIColor(red: 0.12, green: 0.29, blue: 0.22, alpha: 1)

    /// `note` goes at the foot of every page.
    static func render(blocks: [ReportBlock], title: String, note: String? = nil, author: String = "ClearDrive") -> Data {
        // Count pages first, then draw again with "of N".
        let pages = draw(blocks: blocks, title: title, note: note, author: author, total: nil).pages
        return draw(blocks: blocks, title: title, note: note, author: author, total: pages).data
    }

    static func pageCount(of data: Data) -> Int {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider) else { return 0 }
        return document.numberOfPages
    }

    // MARK: Drawing

    private static func draw(blocks: [ReportBlock], title: String, note: String?, author: String, total: Int?) -> (data: Data, pages: Int) {
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: title,
            kCGPDFContextAuthor as String: author,
            kCGPDFContextCreator as String: "ClearDrive",
        ]
        let bounds = CGRect(origin: .zero, size: pageSize)
        let renderer = UIGraphicsPDFRenderer(bounds: bounds, format: format)
        var pages = 0

        let data = renderer.pdfData { context in
            let cg = context.cgContext
            var y = margin
            let bottom = pageSize.height - margin - footerHeight
            let width = pageSize.width - margin * 2

            func finishPage() {
                drawFooter(cg, page: pages, total: total, note: note)
            }

            context.beginPage()
            pages = 1
            CGPDFContextBeginTag(cg, .document, [CGPDFTagProperty.languageText.rawValue: "en"] as CFDictionary)

            for (index, block) in blocks.enumerated() {
                let style = Style(for: block)
                let attributed = style.attributed(block)
                y += style.spaceBefore(first: index == 0)

                // A heading stays with what follows it.
                if style.keepsWithNext, y + style.minimumRoom > bottom {
                    finishPage(); context.beginPage(); pages += 1; y = margin
                }

                var offset = 0
                let length = attributed.length
                let setter = CTFramesetterCreateWithAttributedString(attributed)
                let inset = style.inset
                while offset < length {
                    var fit = CFRange()
                    let room = max(bottom - y, 0)
                    let size = CTFramesetterSuggestFrameSizeWithConstraints(
                        setter, CFRange(location: offset, length: 0),
                        nil, CGSize(width: width - inset * 2, height: room), &fit)
                    if fit.length == 0 {
                        if y > margin + 1 { finishPage(); context.beginPage(); pages += 1; y = margin; continue }
                        fit.length = length - offset   // a page too short for one line: take it whole
                    }
                    let height = ceil(size.height) + style.padding * 2
                    let box = CGRect(x: margin, y: y, width: width, height: height)
                    tagged(cg, style.tag, title: nil) {
                        style.decorate(cg, box: box)
                        drawText(cg, setter: setter, range: CFRange(location: offset, length: fit.length),
                                 in: CGRect(x: margin + inset, y: y + style.padding, width: width - inset * 2, height: ceil(size.height)))
                    }
                    y += height
                    offset += fit.length
                    if offset < length { finishPage(); context.beginPage(); pages += 1; y = margin }
                }
            }
            finishPage()
            endTag(cg)   // document
        }
        return (data, pages)
    }

    private static func endTag(_ cg: CGContext) { CGPDFContextEndTag(cg) }

    private static func tagged(_ cg: CGContext, _ tag: CGPDFTagType, title: String?, _ body: () -> Void) {
        CGPDFContextBeginTag(cg, tag, [:] as CFDictionary)
        body()
        CGPDFContextEndTag(cg)
    }

    /// Core Text draws upward; the PDF page is flipped to top-left, so flip back for the text.
    private static func drawText(_ cg: CGContext, setter: CTFramesetter, range: CFRange, in rect: CGRect) {
        cg.saveGState()
        cg.textMatrix = .identity
        // Local y runs upward from the rect's bottom edge, so the frame lands where `rect` is.
        cg.translateBy(x: 0, y: rect.maxY)
        cg.scaleBy(x: 1, y: -1)
        let path = CGPath(rect: CGRect(x: rect.minX, y: 0, width: rect.width, height: rect.height), transform: nil)
        let frame = CTFramesetterCreateFrame(setter, range, path, nil)
        CTFrameDraw(frame, cg)
        cg.restoreGState()
    }

    private static func drawFooter(_ cg: CGContext, page: Int, total: Int?, note: String?) {
        let text = (note.map { $0 + "   " } ?? "") + (total.map { "Page \(page) of \($0)" } ?? "Page \(page)")
        let style = NSMutableParagraphStyle()
        style.alignment = .right
        let attributed = NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: 9), .foregroundColor: soft, .paragraphStyle: style,
            .ligature: 0,
        ])
        let setter = CTFramesetterCreateWithAttributedString(attributed)
        let rect = CGRect(x: margin, y: pageSize.height - margin + 6, width: pageSize.width - margin * 2, height: 14)
        tagged(cg, .paragraph, title: nil) {
            drawText(cg, setter: setter, range: CFRange(location: 0, length: attributed.length), in: rect)
        }
    }

    // MARK: Styles

    private struct Style {
        let tag: CGPDFTagType
        let keepsWithNext: Bool
        let minimumRoom: CGFloat
        let inset: CGFloat
        let padding: CGFloat
        private let kind: Kind

        enum Kind { case title, verdict, pair, heading, paragraph, bullet, notice, footnote }

        init(for block: ReportBlock) {
            switch block {
            case .title: self = Style(.header1, .title, keep: false, room: 0, inset: 0, padding: 0)
            case .verdict: self = Style(.header2, .verdict, keep: false, room: 0, inset: 0, padding: 0)
            case .pair: self = Style(.paragraph, .pair, keep: false, room: 0, inset: 0, padding: 0)
            case .heading: self = Style(.header3, .heading, keep: true, room: 62, inset: 0, padding: 0)
            case .paragraph: self = Style(.paragraph, .paragraph, keep: false, room: 0, inset: 0, padding: 0)
            case .bullet: self = Style(.listItem, .bullet, keep: false, room: 0, inset: 14, padding: 0)
            case .notice: self = Style(.paragraph, .notice, keep: false, room: 0, inset: 10, padding: 8)
            case .footnote: self = Style(.paragraph, .footnote, keep: false, room: 0, inset: 0, padding: 0)
            }
        }

        private init(_ tag: CGPDFTagType, _ kind: Kind, keep: Bool, room: CGFloat, inset: CGFloat, padding: CGFloat) {
            self.tag = tag; self.kind = kind; self.keepsWithNext = keep
            self.minimumRoom = room; self.inset = inset; self.padding = padding
        }

        func spaceBefore(first: Bool) -> CGFloat {
            if first { return 0 }
            return switch kind {
            case .title: 0
            case .verdict: 4
            case .pair: 2
            case .heading: 11
            case .paragraph: 4
            case .bullet: 2.5
            case .notice: 10
            case .footnote: 4
            }
        }

        func attributed(_ block: ReportBlock) -> NSAttributedString {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            var base: [NSAttributedString.Key: Any] = [.ligature: 0]
            func font(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont { .systemFont(ofSize: size, weight: weight) }

            switch kind {
            case .title:
                base[.font] = font(18, .bold); base[.foregroundColor] = ReportPDF.ink
            case .verdict:
                base[.font] = font(22, .bold); base[.foregroundColor] = ReportPDF.green
            case .heading:
                base[.font] = font(11.5, .bold); base[.foregroundColor] = ReportPDF.green
            case .paragraph:
                base[.font] = font(10, .regular); base[.foregroundColor] = ReportPDF.ink
                paragraph.lineSpacing = 1.2; paragraph.paragraphSpacing = 2
            case .bullet:
                base[.font] = font(10, .regular); base[.foregroundColor] = ReportPDF.ink
                paragraph.lineSpacing = 1.2
            case .notice:
                base[.font] = font(10, .bold); base[.foregroundColor] = ReportPDF.ink
            case .footnote:
                base[.font] = font(9, .regular); base[.foregroundColor] = ReportPDF.soft
            case .pair:
                base[.font] = font(10, .regular); base[.foregroundColor] = ReportPDF.ink
                paragraph.lineSpacing = 1.2
            }
            base[.paragraphStyle] = paragraph

            if case .pair(let label, let value) = block {
                let out = NSMutableAttributedString(string: label + ": ", attributes: base)
                out.addAttribute(.font, value: font(10, .semibold), range: NSRange(location: 0, length: out.length))
                out.append(NSAttributedString(string: value, attributes: base))
                return out
            }
            if case .bullet(let text) = block {
                paragraph.firstLineHeadIndent = 0
                paragraph.headIndent = 0
                return NSAttributedString(string: text, attributes: base)
            }
            return NSAttributedString(string: block.text, attributes: base)
        }

        func decorate(_ cg: CGContext, box: CGRect) {
            switch kind {
            case .notice:
                cg.setStrokeColor(ReportPDF.green.cgColor); cg.setLineWidth(1.2)
                cg.stroke(box.insetBy(dx: 0.6, dy: 0.6))
            case .heading:
                cg.setStrokeColor(UIColor(white: 0.8, alpha: 1).cgColor); cg.setLineWidth(0.5)
                cg.move(to: CGPoint(x: box.minX, y: box.maxY + 2)); cg.addLine(to: CGPoint(x: box.maxX, y: box.maxY + 2)); cg.strokePath()
            case .bullet:
                cg.setFillColor(ReportPDF.ink.cgColor)
                cg.fillEllipse(in: CGRect(x: box.minX + 3, y: box.minY + 4.5, width: 3.5, height: 3.5))
            default: break
            }
        }
    }
}
