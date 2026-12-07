import AppKit
import CourierCore
import SwiftUI

/// The URL bar's text field. A single-line text view rather than a `TextField`, because it marks
/// each `{{variable}}` with a tinted background (orange when the active environment doesn't define
/// it) and shows the variable's value on hover.
struct VariableURLField: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let placeholder: String
    let values: [String: String]
    let environmentName: String?
    /// Offered after typing `{{`.
    let completionNames: [String]
    /// Takes keyboard focus when it first appears, like a new empty tab.
    let focusOnAppear: Bool
    let onSubmit: () -> Void

    static let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    static let height: CGFloat = 18

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> SingleLineScrollView {
        let textView = VariableTextView.make()
        textView.delegate = context.coordinator
        textView.string = text
        textView.placeholder = placeholder
        textView.values = values
        textView.environmentName = environmentName
        textView.completionNames = completionNames
        textView.wantsFocusOnAppear = focusOnAppear
        textView.onFocusChange = { [weak coordinator = context.coordinator] focused in
            coordinator?.focusChanged(focused)
        }
        textView.refreshHighlights()

        let scrollView = SingleLineScrollView()
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: SingleLineScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scrollView.documentView as? VariableTextView else { return }
        // Replaced from outside (a pasted cURL, another tab): keep the caret at the end.
        if textView.string != text, !textView.hasMarkedText() {
            textView.string = text
            textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            textView.refreshHighlights()
        }
        textView.placeholder = placeholder
        textView.completionNames = completionNames
        if textView.values != values || textView.environmentName != environmentName {
            textView.values = values
            textView.environmentName = environmentName
            textView.refreshHighlights()
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: VariableURLField

        init(_ parent: VariableURLField) { self.parent = parent }

        func focusChanged(_ focused: Bool) {
            guard parent.isFocused != focused else { return }
            parent.isFocused = focused
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }

        /// Return sends, Tab moves focus on (a text view would insert them).
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertLineBreak(_:)):
                parent.onSubmit()
                return true
            case #selector(NSResponder.insertTab(_:)):
                textView.window?.selectNextKeyView(nil)
                return true
            case #selector(NSResponder.insertBacktab(_:)):
                textView.window?.selectPreviousKeyView(nil)
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                // Esc lists the variables inside an open `{{`; elsewhere a text view would
                // offer word completion, which a URL has no use for.
                if let textView = textView as? VariableTextView, textView.variablePartialRange != nil {
                    textView.complete(nil)
                }
                return true
            default:
                return false
            }
        }

        /// Keeps the URL on one line. A pasted cURL command keeps its line breaks, because the
        /// tab parses it into a whole request; anything else has them taken out.
        func textView(_ textView: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
            guard let replacement = replacementString, replacement.contains(where: \.isNewline) else { return true }
            let result = (textView.string as NSString).replacingCharacters(in: range, with: replacement)
            if CurlParser.looksLikeCurl(result) { return true }
            let flattened = replacement.split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .joined()
            textView.insertText(flattened, replacementRange: range)
            return false
        }
    }
}

/// Scrolls sideways only, with no scrollers, and keeps the text view at least as wide as itself
/// so a click right of the text puts the caret at the end.
final class SingleLineScrollView: NSScrollView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        borderType = .noBorder
        hasHorizontalScroller = false
        hasVerticalScroller = false
        verticalScrollElasticity = .none
        horizontalScrollElasticity = .allowed
        contentView.drawsBackground = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: VariableURLField.height) }

    override func tile() {
        super.tile()
        guard let textView = documentView as? NSTextView else { return }
        let size = contentSize
        textView.minSize = NSSize(width: size.width, height: size.height)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: size.height)
        textView.sizeToFit()
    }

    /// Vertical wheel movement goes to whatever is behind; sideways scrolls the URL.
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) {
            nextResponder?.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }
}

final class VariableTextView: NSTextView {
    var placeholder = "" {
        didSet { if placeholder != oldValue, string.isEmpty { needsDisplay = true } }
    }
    var values: [String: String] = [:]
    var environmentName: String?
    var completionNames: [String] = []
    var wantsFocusOnAppear = false
    var onFocusChange: ((Bool) -> Void)?

    private var highlights: [(range: NSRange, name: String)] = []
    private var hoveredIndex: Int?
    private var hoverTask: Task<Void, Never>?

    /// TextKit 1, for the layout manager's per-range colors and glyph rects.
    static func make() -> VariableTextView {
        let storage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        layoutManager.addTextContainer(container)
        return VariableTextView(frame: .zero, textContainer: container)
    }

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        configure()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func configure() {
        font = VariableURLField.font
        typingAttributes = [.font: VariableURLField.font, .foregroundColor: NSColor.textColor]
        textColor = .textColor
        insertionPointColor = .controlAccentColor
        drawsBackground = false
        isRichText = false
        importsGraphics = false
        usesFontPanel = false
        allowsUndo = true
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        smartInsertDeleteEnabled = false
        isHorizontallyResizable = true
        isVerticallyResizable = false
        autoresizingMask = [.height]
        textContainer?.widthTracksTextView = false
        textContainer?.heightTracksTextView = false
        textContainer?.lineFragmentPadding = 0
        textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        let lineHeight = NSLayoutManager().defaultLineHeight(for: VariableURLField.font)
        textContainerInset = NSSize(width: 0, height: max(0, (VariableURLField.height - lineHeight) / 2))
        setAccessibilityLabel("URL")
    }

    // MARK: Focus

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard wantsFocusOnAppear, let window else { return }
        wantsFocusOnAppear = false
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window === window else { return }
            window.makeFirstResponder(self)
        }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocusChange?(true) }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted {
            onFocusChange?(false)
            // Back to the start of the URL, like a text field.
            setSelectedRange(NSRange(location: 0, length: 0))
            scroll(.zero)
        }
        return accepted
    }

    // MARK: Highlights

    override func didChangeText() {
        super.didChangeText()
        refreshHighlights()
    }

    func refreshHighlights() {
        let text = string
        highlights = Variables.occurrences(in: text).map { (NSRange($0.range, in: text), $0.name) }
        if let layoutManager {
            let all = NSRange(location: 0, length: (text as NSString).length)
            layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: all)
            for highlight in highlights {
                layoutManager.addTemporaryAttribute(
                    .foregroundColor, value: color(for: highlight.name), forCharacterRange: highlight.range
                )
            }
        }
        if let hoveredIndex, hoveredIndex >= highlights.count { endHover() }
        needsDisplay = true
    }

    private func color(for name: String) -> NSColor {
        values[name] == nil ? .systemOrange : .controlAccentColor
    }

    private func rect(for range: NSRange) -> NSRect? {
        guard let layoutManager, let textContainer else { return nil }
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let bounds = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        let origin = textContainerOrigin
        return bounds.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: -2, dy: 0)
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        for highlight in highlights {
            guard let pill = self.rect(for: highlight.range), pill.intersects(rect) else { continue }
            color(for: highlight.name).withAlphaComponent(0.16).setFill()
            NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
        }
        if string.isEmpty, !placeholder.isEmpty {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: VariableURLField.font, .foregroundColor: NSColor.placeholderTextColor,
            ]
            placeholder.draw(at: textContainerOrigin, withAttributes: attributes)
        }
    }

    // MARK: Completion

    /// The name typed so far after an unclosed `{{` just before the caret (possibly empty).
    var variablePartialRange: NSRange? {
        let caret = selectedRange()
        guard caret.length == 0 else { return nil }
        let before = (string as NSString).substring(to: caret.location)
        guard let partial = Variables.partialName(atEndOf: before) else { return nil }
        let start = NSRange(partial.start..<before.endIndex, in: before)
        let prefixLength = (partial.prefix as NSString).length
        return NSRange(location: start.location + start.length - prefixLength, length: prefixLength)
    }

    /// Typing the second `{` of `{{` opens the list of variables.
    override func insertText(_ text: Any, replacementRange: NSRange) {
        super.insertText(text, replacementRange: replacementRange)
        guard (text as? String) == "{", !completionNames.isEmpty, variablePartialRange?.length == 0 else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.variablePartialRange != nil else { return }
            self.complete(nil)
        }
    }

    override var rangeForUserCompletion: NSRange {
        variablePartialRange ?? NSRange(location: NSNotFound, length: 0)
    }

    override func completions(forPartialWordRange range: NSRange, indexOfSelectedItem index: UnsafeMutablePointer<Int>) -> [String]? {
        guard let partial = variablePartialRange else { return nil }
        let prefix = (string as NSString).substring(with: partial)
        let after = (string as NSString).substring(from: partial.location + partial.length)
        // Inside an existing `{{…}}`, don't add a second pair of closing braces.
        let closing = after.hasPrefix("}}") ? "" : "}}"
        index.pointee = 0
        return Variables.matching(prefix, in: completionNames).map { $0 + closing }
    }

    // MARK: Hover

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas where area.owner === self && area.userInfo?["variables"] != nil {
            removeTrackingArea(area)
        }
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: ["variables": true]
        ))
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let point = convert(event.locationInWindow, from: nil)
        let index = highlights.indices.first { self.rect(for: highlights[$0].range)?.contains(point) ?? false }
        guard index != hoveredIndex else { return }
        hoveredIndex = index
        hoverTask?.cancel()
        guard let index else {
            TooltipPanel.shared.hide(owner: self)
            return
        }
        hoverTask = Task { [weak self] in
            try? await Task.sleep(for: TooltipPanel.shared.delay)
            guard let self, !Task.isCancelled, self.hoveredIndex == index, index < self.highlights.count else { return }
            self.showTooltip(for: index)
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        endHover()
    }

    override func mouseDown(with event: NSEvent) {
        endHover()
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        endHover()
        super.keyDown(with: event)
    }

    private func showTooltip(for index: Int) {
        let highlight = highlights[index]
        guard let pill = rect(for: highlight.range) else { return }
        // Only the part that's scrolled into view.
        let visible = pill.intersection(visibleRect)
        guard !visible.isEmpty else { return }
        let text = Variables.describe(highlight.name, values: values, environmentName: environmentName)
        TooltipPanel.shared.show(text, below: visible, in: self, owner: self)
    }

    private func endHover() {
        hoverTask?.cancel()
        hoverTask = nil
        hoveredIndex = nil
        TooltipPanel.shared.hide(owner: self)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { endHover() }
        super.viewWillMove(toWindow: newWindow)
    }
}
