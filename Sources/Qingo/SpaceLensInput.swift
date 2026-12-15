import SwiftUI
import AppKit

/// Read the actual mouse event: no single-click delay, no keyboard or mouse monitors.
struct LensClickTarget: NSViewRepresentable {
    let perform: (Int, NSEvent.ModifierFlags) -> Void
    let preview: () -> Bool
    func makeNSView(context: Context) -> Target { Target() }
    func updateNSView(_ view: Target, context: Context) {
        view.perform = perform
        view.preview = preview
    }

    final class Target: NSView {
        var perform: ((Int, NSEvent.ModifierFlags) -> Void)?
        var preview: (() -> Bool)?
        override var acceptsFirstResponder: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? {
            if let event = NSApp.currentEvent, event.type == .rightMouseDown || event.modifierFlags.contains(.control) {
                return nil
            }
            return super.hitTest(point)
        }
        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            perform?(event.clickCount, event.modifierFlags)
        }

        // Plain Space usually reaches keyDown. Handle key equivalents too, never outside this row.
        private func handleSpace(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, window.firstResponder === self,
                  window.attachedSheet == nil, !isHiddenOrHasHiddenAncestor,
                  event.type == .keyDown, event.keyCode == 49,
                  event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty else { return false }
            return event.isARepeat || preview?() == true
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool { handleSpace(event) }
        override func keyDown(with event: NSEvent) {
            if !handleSpace(event) { super.keyDown(with: event) }
        }
    }
}

/// Scoped to this page's responder hierarchy. Never intercept editing, another window or a confirmation sheet.
struct LensSelectionKeys: NSViewRepresentable {
    let lens: SpaceLensStore
    func makeNSView(context: Context) -> Receiver { Receiver() }
    func updateNSView(_ view: Receiver, context: Context) { view.lens = lens }

    final class Receiver: NSView {
        weak var lens: SpaceLensStore?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard let window, event.window === window, !isHiddenOrHasHiddenAncestor, window.attachedSheet == nil,
                  !(window.firstResponder is NSText), !(window.firstResponder is NSTextField),
                  let lens, event.type == .keyDown else { return false }
            let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
            if event.keyCode == 53, flags.isEmpty, !lens.showingCollector,
               !lens.showCategoryMap, !lens.collector.isEmpty || lens.selectingAll || lens.highlightedURL != nil {
                lens.clearCollector()
                return true
            }
            guard lens.canSelectAll, flags == [.command],
                  let checkbox = window.firstResponder as? LensItemButton.Target,
                  checkbox.checkboxOwner === lens, checkbox.isEnabled, !checkbox.isHiddenOrHasHiddenAncestor,
                  event.charactersIgnoringModifiers?.lowercased() == "a" else { return false }
            lens.selectCurrentDirectory()
            return true
        }
    }
}

/// Native controls have independent hit regions and VoiceOver roles. Never bind selection to opening a folder.
struct LensItemButton: NSViewRepresentable {
    enum Kind { case check, all, browse, preview }
    let lens: SpaceLensStore
    let kind: Kind
    let label: String
    let help: String
    var checked = false
    var mixed = false
    var enabled = true
    let perform: (NSEvent.ModifierFlags) -> Void

    final class Target: NSButton {
        var invoke: ((NSEvent.ModifierFlags) -> Void)?
        weak var checkboxOwner: SpaceLensStore?
        override var acceptsFirstResponder: Bool { checkboxOwner != nil && isEnabled || super.acceptsFirstResponder }
        private var mousePress: NSEvent?
        override func mouseDown(with event: NSEvent) {
            mousePress = event
            defer { mousePress = nil }
            super.mouseDown(with: event)
        }
        @objc func activateItem(_ sender: NSButton) { activate(with: mousePress ?? NSApp.currentEvent) }
        func activate(with event: NSEvent?) {
            guard isEnabled else { return }
            if checkboxOwner != nil { window?.makeFirstResponder(self) }
            invoke?(event?.modifierFlags ?? [])
        }
    }

    func makeNSView(context: Context) -> Target {
        let button = Target(frame: .zero)
        button.title = ""
        button.target = button
        button.action = #selector(Target.activateItem(_:))
        switch kind {
        case .check, .all:
            button.setButtonType(.switch)
            if kind == .all { button.allowsMixedState = true; button.title = "全选" }
            button.controlSize = .regular
        case .browse, .preview:
            button.setButtonType(.momentaryPushIn)
            button.isBordered = false
            button.image = NSImage(systemSymbolName: kind == .preview ? "eye" : "chevron.right", accessibilityDescription: nil)
            button.imagePosition = .imageOnly
            button.contentTintColor = .secondaryLabelColor
        }
        return button
    }

    func updateNSView(_ button: Target, context: Context) {
        // A native NSButton flips before invoking the target. Restore the bound state on
        // no-op Shift presses, cancellation, or while a detached range is being verified.
        button.invoke = { [weak button] flags in
            perform(flags)
            if kind == .check || kind == .all {
                button?.state = mixed ? .mixed : checked ? .on : .off
            }
        }
        button.checkboxOwner = kind == .check || kind == .all ? lens : nil
        button.toolTip = help
        button.setAccessibilityLabel(label)
        button.setAccessibilityHelp(help)
        button.isEnabled = enabled
        if kind == .check || kind == .all { button.state = mixed ? .mixed : checked ? .on : .off }
    }
}

/// Behind list content only. Unlike a parent tap recognizer, this never observes clicks
/// delivered to a row, checkbox, preview, navigation button or sheet.
struct LensBlankTarget: NSViewRepresentable {
    let lens: SpaceLensStore
    func makeNSView(context: Context) -> Target { Target() }
    func updateNSView(_ view: Target, context: Context) { view.lens = lens }
    final class Target: NSView {
        weak var lens: SpaceLensStore?
        override func mouseDown(with event: NSEvent) {
            guard event.type == .leftMouseDown, event.window === window, window?.attachedSheet == nil,
                  event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty else { return }
            lens?.clearOnBlankClick()
        }
    }
}
