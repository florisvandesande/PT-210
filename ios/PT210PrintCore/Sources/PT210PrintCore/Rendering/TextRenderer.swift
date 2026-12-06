import CoreGraphics
import Foundation
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

public enum TextRenderer {
    public static func render(_ content: PrintContent, settings: RenderSettings) throws -> CGImage {
        let attributed: NSAttributedString
        switch content {
        case .plainText(let text):
            attributed = NSAttributedString(
                string: normalizeHorizontalRules(in: text),
                attributes: attributes(settings)
            )
        case .markdown(let markdown):
            let normalized = normalizeMarkdownForPrint(markdown)
#if canImport(UIKit)
            if #available(iOS 15.0, macCatalyst 15.0, *) {
                let value = try AttributedString(
                    markdown: normalized,
                    options: .init(interpretedSyntax: .full)
                )
                let mutable = NSMutableAttributedString(value)
                restoreMarkdownLineBreaks(in: mutable)
                let fullRange = NSRange(location: 0, length: mutable.length)
                let markdownAttributes = attributes(settings, paragraphSpacing: 8)
                let baseFont = markdownAttributes[.font]!
                mutable.addAttributes(markdownAttributes.filter { $0.key != .font }, range: fullRange)
                mutable.addAttribute(.font, value: baseFont, range: fullRange)
                applyMarkdownHeadingSizes(to: mutable, from: value)
                applyMarkdownInlineStyles(to: mutable, from: value)
                applyMarkdownListIndentation(to: mutable, settings: settings)
                attributed = mutable
            } else {
                attributed = NSAttributedString(
                    string: markdownTextWithRestoredLineBreaks(normalized),
                    attributes: attributes(settings)
                )
            }
#else
            let value = try AttributedString(
                markdown: normalized,
                options: .init(interpretedSyntax: .full)
            )
            let mutable = NSMutableAttributedString(value)
            restoreMarkdownLineBreaks(in: mutable)
            let fullRange = NSRange(location: 0, length: mutable.length)
            let markdownAttributes = attributes(settings, paragraphSpacing: 8)
            let baseFont = markdownAttributes[.font]!
            mutable.addAttributes(markdownAttributes.filter { $0.key != .font }, range: fullRange)
            mutable.addAttribute(.font, value: baseFont, range: fullRange)
            applyMarkdownHeadingSizes(to: mutable, from: value)
            applyMarkdownInlineStyles(to: mutable, from: value)
            applyMarkdownListIndentation(to: mutable, settings: settings)
            attributed = mutable
#endif
        case .html, .image:
            throw PrintError.unsupportedContent
        }
        guard attributed.length > 0 else { throw PrintError.renderFailed }

        let width = CGFloat(max(1, settings.pageWidthPixels - settings.horizontalMargin * 2))
        let bounds = attributed.boundingRect(
            with: CGSize(width: width, height: 100_000),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        ).integral
        guard bounds.height < 100_000 else { throw PrintError.inputTooLarge }
        // Render type above the printer's native resolution before reducing it
        // to 384 dots. This stabilizes curves and diagonal strokes.
#if canImport(UIKit)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: max(1, bounds.height)), format: format)
        return renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: renderer.format.bounds.size))
            attributed.draw(
                with: CGRect(origin: .zero, size: renderer.format.bounds.size),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )
        }.cgImage!
#else
        let scale: CGFloat = 3
        let pointHeight = max(1, Int(ceil(bounds.height)))
        let pixelWidth = max(1, Int(ceil(width * scale)))
        let pixelHeight = max(1, Int(ceil(CGFloat(pointHeight) * scale)))
        var pixels = [UInt8](repeating: 255, count: pixelWidth * pixelHeight * 4)
        guard let context = CGContext(
            data: &pixels,
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bytesPerRow: pixelWidth * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw PrintError.renderFailed }
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight))
        context.saveGState()
        context.scaleBy(x: scale, y: scale)
        let previousContext = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        attributed.draw(
            with: CGRect(x: 0, y: 0, width: width, height: CGFloat(pointHeight)),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            context: nil
        )
        NSGraphicsContext.current = previousContext
        context.restoreGState()
        guard let image = context.makeImage() else { throw PrintError.renderFailed }
        return image
#endif
    }

    private static func normalizeHorizontalRules(in text: String) -> String {
        let ruleCharacters = CharacterSet(charactersIn: "-–—_─━")
        return text
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { line -> String in
                let value = String(line)
                let trimmed = value.trimmingCharacters(in: .whitespaces)
                guard trimmed.count >= 3,
                      trimmed.unicodeScalars.allSatisfy(ruleCharacters.contains) else {
                    return value
                }
                return String(repeating: "─", count: trimmed.count)
            }
            .joined(separator: "\n")
    }

    private static func normalizeLineEndings(in text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n")
    }

    /// `AttributedString(markdown:)` stores list bullets as presentation
    /// metadata. That metadata is lost when UIKit draws the resulting
    /// NSAttributedString, which previously joined every list item together.
    /// Convert list markers into printable glyphs while preserving paragraph breaks.
    private static func normalizeMarkdownForPrint(_ markdown: String) -> String {
        let lineNormalized = normalizeLineEndings(in: markdown)
        let normalizedRules = normalizeHorizontalRules(in: lineNormalized)
        let lineBreakMarker = "\u{E000}"
        var isInsideList = false
        return normalizedRules
            .split(separator: "\n", omittingEmptySubsequences: false)
            .compactMap { sourceLine -> String? in
                let line = String(sourceLine)
                let leadingCount = line.prefix { $0 == " " || $0 == "\t" }.count
                let leading = String(line.prefix(leadingCount))
                let trimmed = String(line.dropFirst(leadingCount))
                if trimmed.isEmpty { return "" }

                let listMarker = ["- ", "* ", "+ "].first { trimmed.hasPrefix($0) }
                let listBody = listMarker.map { String(trimmed.dropFirst($0.count)) } ?? trimmed
                let lowercaseBody = listBody.lowercased()
                if lowercaseBody.hasPrefix("[ ] ") || lowercaseBody.hasPrefix("[x] ") {
                    let item = listBody.dropFirst(4).trimmingCharacters(in: .whitespaces)
                    guard !item.isEmpty else { return nil }
                    let checkbox = lowercaseBody.hasPrefix("[x] ") ? "☒" : "☐"
                    isInsideList = true
                    return "\(listIndentation(for: leading))\(checkbox)\t\(item)\(lineBreakMarker)"
                }

                if let listMarker {
                    let item = trimmed.dropFirst(listMarker.count).trimmingCharacters(in: .whitespaces)
                    guard !item.isEmpty else { return nil }
                    isInsideList = true
                    return "\(listIndentation(for: leading))•\t\(item)\(lineBreakMarker)"
                }

                if leadingCount > 0, isInsideList {
                    return "\(listIndentation(for: leading))\(trimmed)\(lineBreakMarker)"
                }

                isInsideList = false
                return "\(line)\(lineBreakMarker)"
            }
            .joined(separator: "\n")
    }

    private static func markdownTextWithRestoredLineBreaks(_ markdown: String) -> String {
        markdown.replacingOccurrences(of: "\u{E000}", with: "\n")
    }

    private static func restoreMarkdownLineBreaks(in attributed: NSMutableAttributedString) {
        attributed.mutableString.replaceOccurrences(
            of: "\u{E000}",
            with: "\n",
            options: [],
            range: NSRange(location: 0, length: attributed.length)
        )
    }

    private static func listIndentation(for leadingWhitespace: String) -> String {
        let visualSpaces = leadingWhitespace.reduce(into: 0) { count, character in
            count += character == "\t" ? 4 : 1
        }
        let level = visualSpaces / 2
        return String(repeating: "\u{00A0}", count: level * 2)
    }

    private static func applyMarkdownListIndentation(
        to attributed: NSMutableAttributedString,
        settings: RenderSettings
    ) {
        let value = attributed.string as NSString
        var location = 0
        while location < value.length {
            let paragraphRange = value.paragraphRange(for: NSRange(location: location, length: 0))
            let paragraph = value.substring(with: paragraphRange)
            let markerLocation = paragraph.firstIndex { ["•", "☐", "☒"].contains($0) }
            let prefix = markerLocation.map { paragraph[..<$0] } ?? paragraph.prefix { $0 == "\u{00A0}" }
            let prefixIsIndentation = prefix.allSatisfy {
                $0 == " " || $0 == "\t" || $0 == "\u{00A0}"
            }

            if prefixIsIndentation, markerLocation != nil || !prefix.isEmpty {
                let nestingLevel = prefix.filter { $0 == "\u{00A0}" }.count / 2
                let style = NSMutableParagraphStyle()
                style.lineSpacing = settings.lineSpacing
                if markerLocation != nil {
                    let wrappedLineIndent = CGFloat(28 + nestingLevel * 14)
                    style.firstLineHeadIndent = 0
                    style.headIndent = wrappedLineIndent
                    style.paragraphSpacing = 4
                    style.tabStops = [NSTextTab(textAlignment: .left, location: wrappedLineIndent)]
                    style.defaultTabInterval = 28
                } else {
                    let contentLevel = max(0, nestingLevel - 1)
                    let contentIndent = CGFloat(28 + contentLevel * 14)
                    style.firstLineHeadIndent = contentIndent
                    style.headIndent = contentIndent
                    style.paragraphSpacing = 8
                }
                attributed.addAttribute(.paragraphStyle, value: style, range: paragraphRange)
            }
            location = NSMaxRange(paragraphRange)
        }
    }

    @available(macOS 12.0, iOS 15.0, macCatalyst 15.0, *)
    private static func applyMarkdownHeadingSizes(
        to attributed: NSMutableAttributedString,
        from markdown: AttributedString
    ) {
        guard attributed.length > 0 else { return }
        var headingRanges: [(range: NSRange, level: Int)] = []
        for run in markdown.runs {
            guard let intent = run.presentationIntent else { continue }
            let level = intent.components.compactMap { component -> Int? in
                guard case .header(let level) = component.kind else { return nil }
                return level
            }.last
            guard let level else { continue }
            guard (1...6).contains(level) else { continue }
            headingRanges.append((NSRange(run.range, in: markdown), level))
        }

        let value = attributed.string as NSString
        for heading in headingRanges.sorted(by: { $0.range.location > $1.range.location }) {
            let paragraphRange = value.paragraphRange(for: heading.range)
            let size: CGFloat = switch heading.level {
            case 1: 52
            case 2: 44
            case 3: 36
            default: 28
            }
#if canImport(UIKit)
            let font = UIFont.systemFont(ofSize: size, weight: .bold)
#else
            let font = NSFont.systemFont(ofSize: size, weight: .bold)
#endif
            attributed.addAttribute(.font, value: font, range: paragraphRange)
            if let existingStyle = attributed.attribute(.paragraphStyle, at: paragraphRange.location, effectiveRange: nil) as? NSParagraphStyle,
               let style = existingStyle.mutableCopy() as? NSMutableParagraphStyle {
                style.paragraphSpacingBefore = heading.level == 1 ? 0 : 8
                style.paragraphSpacing = max(style.paragraphSpacing, 10)
                attributed.addAttribute(.paragraphStyle, value: style, range: paragraphRange)
            }
        }
    }

    @available(macOS 12.0, iOS 15.0, macCatalyst 15.0, *)
    private static func applyMarkdownInlineStyles(
        to attributed: NSMutableAttributedString,
        from markdown: AttributedString
    ) {
        for run in markdown.runs {
            guard let intent = run.inlinePresentationIntent else { continue }
            let range = NSRange(run.range, in: markdown)
            guard range.length > 0,
                  let currentFont = attributed.attribute(.font, at: range.location, effectiveRange: nil) else {
                continue
            }

            let pointSize: CGFloat
#if canImport(UIKit)
            pointSize = (currentFont as? UIFont)?.pointSize ?? 28
            let font: UIFont
            if intent.contains(.code) {
                font = UIFont.monospacedSystemFont(ofSize: pointSize, weight: .regular)
            } else if let currentFont = currentFont as? UIFont {
                var traits = currentFont.fontDescriptor.symbolicTraits
                if intent.contains(.stronglyEmphasized) { traits.insert(.traitBold) }
                if intent.contains(.emphasized) { traits.insert(.traitItalic) }
                let descriptor = currentFont.fontDescriptor.withSymbolicTraits(traits) ?? currentFont.fontDescriptor
                font = UIFont(descriptor: descriptor, size: pointSize)
            } else {
                font = UIFont.systemFont(ofSize: pointSize)
            }
#else
            let current = currentFont as? NSFont
            pointSize = current?.pointSize ?? 28
            let font: NSFont
            if intent.contains(.code) {
                font = NSFont.monospacedSystemFont(ofSize: pointSize, weight: .regular)
            } else if let current {
                var traits = current.fontDescriptor.symbolicTraits
                if intent.contains(.stronglyEmphasized) { traits.insert(.bold) }
                if intent.contains(.emphasized) { traits.insert(.italic) }
                let descriptor = current.fontDescriptor.withSymbolicTraits(traits)
                font = NSFont(descriptor: descriptor, size: pointSize) ?? current
            } else {
                font = NSFont.systemFont(ofSize: pointSize)
            }
#endif
            attributed.addAttribute(.font, value: font, range: range)
            if intent.contains(.strikethrough) {
                attributed.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            }
        }
    }

    private static func attributes(
        _ settings: RenderSettings,
        paragraphSpacing: CGFloat = 0
    ) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = settings.lineSpacing
        paragraph.paragraphSpacing = paragraphSpacing
        paragraph.alignment = switch settings.alignment {
        case .leading: .left
        case .center: .center
        case .trailing: .right
        }
#if canImport(UIKit)
        let font: Any = UIFont.systemFont(ofSize: settings.textFontSize)
        let foregroundColor: Any = UIColor.black
#else
        let font: Any = NSFont.systemFont(ofSize: settings.textFontSize)
        let foregroundColor: Any = NSColor.black
#endif
        return [.font: font, .foregroundColor: foregroundColor, .paragraphStyle: paragraph]
    }
}
