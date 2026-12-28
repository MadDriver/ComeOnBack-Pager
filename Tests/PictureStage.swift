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
