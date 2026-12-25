//
//  UndoNotices.swift
//  ComeOnBack Pager
//
//  "TA is off MO1", with Undo, for a few seconds after a tap took somebody off position. It
//  lies over the foot of the board and pushes nothing aside. One for each person, by name,
//  the latest on top. Then "TA is back on MO1", only if their time there started again.
//

import SwiftUI

struct UndoNotices: View {
    @EnvironmentObject var pagingVM: PagingViewModel
    @Environment(\.dynamicTypeSize) private var textSize

    /// More would hide the board. The oldest gives way, and is the first to go anyway.
    private var limit: Int { textSize.isAccessibilitySize ? 2 : 3 }
    private var restarted: [RestartedTime] { Array(pagingVM.restartedTimes.prefix(1)) }
    private var offers: [UndoOffer] { Array(pagingVM.undoOffers.prefix(limit - restarted.count)) }
    private var shown: [String] { restarted.map(\.id.uuidString) + offers.map(\.id.uuidString) }

    var body: some View {
        VStack(spacing: Spacing.sm) {
            ForEach(restarted) { notice($0) }
            ForEach(offers) { notice($0) }
        }
        .frame(maxWidth: textSize.isAccessibilitySize ? .infinity : 560)
        .padding(shown.isEmpty ? 0 : Spacing.lg)
    }

    private func notice(_ restarted: RestartedTime) -> some View {
        onTop(BannerStrip(
            color: .quiet, icon: "clock.arrow.circlepath", title: restarted.title, detail: restarted.detail, shown: shown
        ) { EmptyView() })
        .onAppear { announce("\(restarted.title). \(restarted.detail)") }
    }

    private func notice(_ offer: UndoOffer) -> some View {
        onTop(BannerStrip(color: .quiet, icon: "arrowshape.right", title: offer.off.title, shown: shown) {
            if pagingVM.isRunning(offer.action) {
                ProgressView()
            } else {
                Button("Undo") { Task { await pagingVM.undo(offer) } }
                    .buttonStyle(.main)
                    .controlSize(.large)
                    .accessibilityLabel("Undo: \(offer.action.summary)")
            }
        })
        .onAppear { announce("\(offer.off.title). Undo is available.") }
    }

    /// Rows lie behind it: they must neither show through nor take its taps.
    private func onTop(_ strip: some View) -> some View {
        strip
            .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: Radius.card))
            .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.quiet, lineWidth: 1) }
            .contentShape(Rectangle())
            .accessibilityElement(children: .contain)
    }

    /// After whatever VoiceOver is saying about the row that has just gone.
    private func announce(_ words: String) {
        UIAccessibility.post(notification: .announcement, argument: NSAttributedString(
            string: words,
            attributes: [.accessibilitySpeechQueueAnnouncement: true]
        ))
    }
}
