import AppKit
import SwiftUI

/// Lightweight native NSTextView with basic Markdown highlighting (no WebView overhead).
struct MarkdownTextView: NSViewRepresentable {
    @Binding var text: String
    var onCommitImmediate: (() -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true

        guard let textView = scrollView.documentView as? NSTextView else {
            return scrollView
        }

        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.textContainerInset = NSSize(width: 8, height: 10)
        textView.font = NSFont.systemFont(ofSize: 13.5)
        textView.textColor = .labelColor
        textView.string = text

        context.coordinator.applyHighlighting(to: textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? NSTextView else { return }
        if textView.string != text {
            let selectedRanges = textView.selectedRanges
            textView.string = text
            context.coordinator.applyHighlighting(to: textView)
            textView.selectedRanges = selectedRanges
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownTextView
        private var isApplyingAttributes = false

        init(parent: MarkdownTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard !isApplyingAttributes,
                  let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
            applyHighlighting(to: textView)
        }

        func textDidEndEditing(_ notification: Notification) {
            parent.onCommitImmediate?()
        }

        func applyHighlighting(to textView: NSTextView) {
            guard let storage = textView.textStorage else { return }
            let fullString = storage.string
            let fullRange = NSRange(location: 0, length: (fullString as NSString).length)
            guard fullRange.length > 0 else { return }

            isApplyingAttributes = true
            defer { isApplyingAttributes = false }

            let selected = textView.selectedRanges
            let baseFont = NSFont.systemFont(ofSize: 13.5)
            let boldFont = NSFont.boldSystemFont(ofSize: 13.5)
            let headingFont = NSFont.boldSystemFont(ofSize: 15.5)
            let monoFont = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)

            storage.beginEditing()
            storage.setAttributes([
                .font: baseFont,
                .foregroundColor: NSColor.labelColor
            ], range: fullRange)

            // Headings (# ...)
            Self.applyRegex(#"(?m)^#{1,6}\s+.*$"#, in: fullString) { matchRange in
                storage.addAttributes([
                    .font: headingFont,
                    .foregroundColor: NSColor.labelColor
                ], range: matchRange)
            }

            // Bold (**...**)
            Self.applyRegex(#"\*\*[^*\n]+\*\*"#, in: fullString) { matchRange in
                storage.addAttribute(.font, value: boldFont, range: matchRange)
            }

            // Inline code (`...`)
            Self.applyRegex(#"`[^`\n]+`"#, in: fullString) { matchRange in
                storage.addAttributes([
                    .font: monoFont,
                    .backgroundColor: NSColor.quaternaryLabelColor.withAlphaComponent(0.25)
                ], range: matchRange)
            }

            // List bullets / checkboxes
            Self.applyRegex(#"(?m)^\s*([-*+]|\d+\.)\s+(\[[ xX]\]\s+)?"#, in: fullString) { matchRange in
                storage.addAttribute(.foregroundColor, value: NSColor.systemOrange, range: matchRange)
            }

            storage.endEditing()
            textView.selectedRanges = selected
        }

        private static func applyRegex(_ pattern: String, in string: String, handler: (NSRange) -> Void) {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
            let nsRange = NSRange(location: 0, length: (string as NSString).length)
            for match in regex.matches(in: string, range: nsRange) {
                handler(match.range)
            }
        }
    }
}
