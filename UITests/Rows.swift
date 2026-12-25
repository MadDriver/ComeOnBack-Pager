//
//  Rows.swift
//  ComeOnBackPagerUITests
//

import XCTest

extension XCUIElement {
    /// Whose row it is: initials, name and whether they have the app are one element.
    func initials(_ who: String) -> XCUIElement {
        descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", who, who + ", ")).firstMatch
    }
}
