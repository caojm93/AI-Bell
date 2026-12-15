import AppKit
import SwiftUI
import XCTest
@testable import AIBell

@MainActor
final class CloudFocusTests: XCTestCase {
    private final class Panel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    func testLoginTabOrder() async throws {
        try await checkTabOrder(registering: false)
    }

    func testRegistrationTabOrder() async throws {
        try await checkTabOrder(registering: true)
    }

    private func checkTabOrder(registering: Bool) async throws {
        let suite = "Focus.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("https://example.test", forKey: "cloudSync.service")
        let store = UsageStore(providers: [], availabilityChecker: FixedProviderAvailabilityChecker(installed: []))
        let sync = CloudSyncController(store: store, defaults: defaults)
        let panel = Panel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 700),
                          styleMask: .borderless, backing: .buffered, defer: false)
        defer { panel.orderOut(nil) }
        let host = NSHostingController(rootView: CloudSyncSettingsView(sync: sync, maxPanelHeight: 700, goBack: {}))
        panel.contentViewController = host
        panel.makeKeyAndOrderFront(nil)
        try await Task.sleep(for: .milliseconds(150))
        func fields(_ view: NSView) -> [NSTextField] {
            if let field = view as? NSTextField, field.isEditable { return [field] }
            return view.subviews.flatMap { fields($0) }
        }
        if registering {
            // The register segment sits directly above the account field.
            let field = try XCTUnwrap(fields(host.view).dropFirst().first)
            let frame = field.convert(field.bounds, to: nil)
            let point = NSPoint(x: frame.midX + frame.width / 4, y: frame.maxY + 26)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let click = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                NSApp.sendEvent(click)
            }
            try await Task.sleep(for: .milliseconds(250))
        }
        let inputs = fields(host.view)
        XCTAssertEqual(inputs.count, registering ? 5 : 4)
        let account = try XCTUnwrap(inputs.dropFirst().first)
        let password = try XCTUnwrap(inputs.first { $0 is NSSecureTextField })
        XCTAssertTrue(panel.makeFirstResponder(account))
        try await Task.sleep(for: .milliseconds(75))
        func tab(reverse: Bool) async throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
                modifierFlags: reverse ? [.shift] : [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: panel.windowNumber, context: nil, characters: reverse ? "\u{19}" : "\t",
                charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48))
            NSApp.sendEvent(event)
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertTrue(account.currentEditor() === panel.firstResponder, "Expected account on line \(#line)")
        try await tab(reverse: false)
        XCTAssertTrue(password.currentEditor() === panel.firstResponder, "Tab went to field \(inputs.firstIndex(where: { $0.currentEditor() != nil }) ?? -1)")
        if registering {
            let confirm = try XCTUnwrap(inputs.last { $0 is NSSecureTextField })
            XCTAssertFalse(confirm === password)
            try await tab(reverse: false)
            XCTAssertTrue(confirm.currentEditor() === panel.firstResponder, "Tab should focus confirmation")
            try await tab(reverse: true)
            XCTAssertTrue(password.currentEditor() === panel.firstResponder, "Shift-Tab should focus password")
        }
        try await tab(reverse: true)
        XCTAssertTrue(account.currentEditor() === panel.firstResponder, "Expected account on line \(#line)")
    }
}
