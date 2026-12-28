//
//  PictureStage.swift
//  ComeOnBackPagerTests
//
//  Draws a screen at a chosen iPad size, text size and theme, and keeps the picture with the
//  test result. For looking at every screen and state side by side, not for asserting.
//

import SwiftUI
import XCTest
@testable import ComeOnBack_Pager

/// The points of an iPad in landscape.
struct ScreenSize {
    let name: String
    let width: CGFloat
    let height: CGFloat

    /// The smallest iPad the app runs on.
    static let smallest = ScreenSize(name: "1024", width: 1024, height: 768)
    static let elevenInch = ScreenSize(name: "1194", width: 1194, height: 834)
    /// The 13 inch iPad Pro.
    static let largest = ScreenSize(name: "1376", width: 1376, height: 1032)
}

@MainActor
final class PictureStage {
    private var window: UIWindow?
    private let test: XCTestCase

    init(for test: XCTestCase) { self.test = test }

    func show(
        _ view: some View, on screen: ScreenSize = .smallest, scheme: ColorScheme = .dark,
        text: DynamicTypeSize = .large
    ) throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window?.isHidden = true
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: screen.width, height: screen.height)
        window.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
        window.rootViewController = UIHostingController(
            rootView: view.dynamicTypeSize(text).preferredColorScheme(scheme)
        )
        window.makeKeyAndVisible()
        self.window = window
    }

    /// The window once it has looked the same three times in a row, or after five seconds:
    /// a picture of something still moving is worth more here than none.
    func picture() async throws -> UIImage {
        let deadline = Date().addingTimeInterval(5)
        var picture = draw(), unchanged = 0
        while unchanged < 2, Date() < deadline {
            try await Task.sleep(nanoseconds: 100_000_000)
            let next = draw()
            unchanged = next.pngData() == picture.pngData() ? unchanged + 1 : 0
            picture = next
        }
        return picture
    }

    func keep(_ name: String) async throws {
        let attachment = XCTAttachment(image: try await picture())
        attachment.name = name
        attachment.lifetime = .keepAlways
        test.add(attachment)
    }

    /// The picture's words, and its buttons by the words on them.
    func buttons() async throws -> PictureButtons {
        let picture = try await picture()
        let image = try XCTUnwrap(picture.cgImage)
        return try PictureButtons(image, size: window?.bounds.size ?? .zero)
    }

    /// What a finger there would touch.
    func touched(at point: CGPoint) -> UIView? { window?.hitTest(point, with: nil) }

    /// Whatever is shown over the screen: a form, or a question.
    var presented: UIViewController? { window?.rootViewController?.presentedViewController }

    /// Whether some list or form on the screen is higher than its room.
    var hasSomethingToScroll: Bool {
        var views: [UIView] = window.map { [$0] } ?? []
        while let view = views.popLast() {
            if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height + 1 { return true }
            views += view.subviews
        }
        return false
    }

    /// The question on top of everything else, if there is one.
    var question: UIAlertController? {
        var top = window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top as? UIAlertController
    }

    /// Presses the button that VoiceOver reads out like this, as VoiceOver does. Waits for it.
    func press(_ spoken: String) async throws {
        ScreenReading.turnOn()
        let window = try XCTUnwrap(window)
        for _ in 0..<100 {
            if let button = ScreenReading.element(spoken, in: window), button.accessibilityActivate() { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw NotThere(spoken: spoken, instead: ScreenReading.labels(in: window))
    }

    /// All that VoiceOver stops at, in its order. "" is something without words.
    func spoken() async throws -> [String] {
        ScreenReading.turnOn()
        let window = try XCTUnwrap(window)
        for _ in 0..<100 where ScreenReading.labels(in: window).isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }
        return ScreenReading.elements(in: window).map { $0.accessibilityLabel ?? "" }
    }

    /// Answers the question with this button, while it is still up: SwiftUI's buttons do nothing
    /// once their question has been taken away.
    func answer(_ title: String) async throws {
        for _ in 0..<100 where question == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        let question = try XCTUnwrap(question, "Nothing asks")
        let button = try XCTUnwrap(question.actions.first { $0.title == title }, "\(question.actions.map(\.title))")
        let handler = try XCTUnwrap(button.value(forKey: "handler"))
        unsafeBitCast(handler as AnyObject, to: (@convention(block) (UIAlertAction) -> Void).self)(button)
        // Only the question: with nothing over it, `dismiss` would close the screen below as well.
        guard self.question === question, !question.isBeingDismissed else { return }
        await withCheckedContinuation { done in question.dismiss(animated: false) { done.resume() } }
    }

    struct NotThere: Error, CustomStringConvertible {
        let spoken: String
        let instead: [String]
        var description: String { "No \"\(spoken)\" to press among: \(instead)" }
    }

    func close() {
        window?.isHidden = true
        window = nil
    }

    private func draw() -> UIImage {
        guard let window else { return UIImage() }
        return UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }
}

/// The screen as VoiceOver gets it.
@MainActor
private enum ScreenReading {
    private static var isOn = false

    /// SwiftUI describes its views only if something asks for it, as a UI test does.
    static func turnOn() {
        guard !isOn else { return }
        isOn = true
        guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW),
              let symbol = dlsym(library, "_AXSSetAutomationEnabled") else { return }
        unsafeBitCast(symbol, to: (@convention(c) (Int32) -> Void).self)(1)
    }

    static func element(_ label: String, in window: UIWindow) -> NSObject? {
        elements(in: window).first { $0.accessibilityLabel == label && $0.accessibilityTraits.contains(.button) }
    }

    static func labels(in window: UIWindow) -> [String] { elements(in: window).compactMap(\.accessibilityLabel) }

    static func elements(in object: NSObject) -> [NSObject] {
        if object.isAccessibilityElement { return [object] }
        if let view = object as? UIView, view.isHidden { return [] }
        var children = (object.accessibilityElements ?? []).compactMap { $0 as? NSObject }
        if children.isEmpty {
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 {
                children = (0..<count).compactMap { object.accessibilityElement(at: $0) as? NSObject }
            }
        }
        if children.isEmpty, let view = object as? UIView { children = view.subviews }
        return children.flatMap(elements)
    }
}
