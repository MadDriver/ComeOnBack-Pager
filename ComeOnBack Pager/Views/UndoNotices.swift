//
//  UndoNotices.swift
//  ComeOnBack Pager
//
//  "TA is off MO1", with Undo, for a few seconds after a tap took somebody off position. It
//  lies over the foot of the board and pushes nothing aside. One for each person, by name,
//  the latest on top.
//

import SwiftUI

struct UndoNotices: View {
    @EnvironmentObject var pagingVM: PagingViewModel
    @Environment(\.dynamicTypeSize) private var textSize

    /// More would hide the board. The oldest gives way, and is the first to go anyway.
    private var offers: [UndoOffer] { Array(pagingVM.undoOffers.prefix(textSize.isAccessibilitySize ? 2 : 3)) }

    var body: some View {
        VStack(spacing: Spacing.sm) {
            ForEach(offers) { notice($0) }
        }
        .frame(maxWidth: textSize.isAccessibilitySize ? .infinity : 560)
        .padding(offers.isEmpty ? 0 : Spacing.lg)
    }

    private func notice(_ offer: UndoOffer) -> some View {
        BannerStrip(
            color: .quiet, icon: "arrowshape.right", title: offer.off.title, detail: offer.off.consequence,
            shown: offers.map(\.id.uuidString)
        ) {
            if pagingVM.isRunning(offer.action) {
                ProgressView()
            } else {
                Button("Undo") { Task { await pagingVM.undo(offer) } }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .accessibilityLabel("Undo: \(offer.action.summary)")
            }
        }
        // Rows lie behind it: they must neither show through nor take its taps.
        .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: Radius.card))
        .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.quiet, lineWidth: 1) }
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .onAppear { announce(offer) }
    }

    /// After whatever VoiceOver is saying about the row that has just gone.
    private func announce(_ offer: UndoOffer) {
        UIAccessibility.post(notification: .announcement, argument: NSAttributedString(
            string: "\(offer.off.title). Undo is available.",
            attributes: [.accessibilitySpeechQueueAnnouncement: true]
        ))
    }
}
