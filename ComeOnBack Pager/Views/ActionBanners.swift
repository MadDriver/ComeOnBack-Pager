//
//  ActionBanners.swift
//  ComeOnBack Pager
//
//  The one place the outcome of a write is reported: not sent or not known to be (a strong
//  frame, no colour: red is kept for a late page), accepted but not on the board yet, and,
//  on the board only, the question a page raises about an unassigned plan (both amber, for
//  waiting). Also says when the board itself is old. Inline rather than alerts, because
//  an alert raised by the board cannot appear over a full-screen cover and only one can show
//  at a time.
//

import SwiftUI

struct ActionBanners: View {
    @EnvironmentObject var pagingVM: PagingViewModel

    /// What this screen's own buttons do. Those banners have no Retry: the button sends
    /// the current selection, which may have changed since the attempt that failed.
    var ownActions: [ConsoleAction] = []
    var showsPlanPrompts = false

    private let visibleLimit = 3

    private var isEmpty: Bool {
        pagingVM.failures.isEmpty && pagingVM.notYetOnBoard.isEmpty
            && !(showsPlanPrompts && !pagingVM.planPrompts.isEmpty)
    }

    var body: some View {
        // Ticks because a board grows old without anything being published.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            if let date = pagingVM.outdatedBoardDate {
                BannerStrip(
                    color: .pendingOrange, icon: "wifi.exclamationmark",
                    title: Self.age(of: date, at: pagingVM.now()),
                    detail: "Last update \(pagingVM.clock.time(at: date).stringValue)"
                        + (pagingVM.clock.timeOnThisIPad(at: date).map { ", \($0.stringValue) on this iPad" } ?? "")
                        + ". Others may have changed it since. Trying again."
                ) { EmptyView() }
                .padding(.horizontal, Spacing.lg)
                .padding(.top, Spacing.sm)
            }
        }
        if !isEmpty {
            VStack(spacing: Spacing.sm) {
                ForEach(pagingVM.failures.prefix(visibleLimit)) { failure in
                    failureBanner(failure)
                }
                if pagingVM.failures.count > visibleLimit {
                    Text("\(pagingVM.failures.count - visibleLimit) more not shown")
                        .font(.subheadline.weight(.semibold))
                }
                if !pagingVM.notYetOnBoard.isEmpty {
                    BannerStrip(
                        color: .pendingOrange, icon: "arrow.triangle.2.circlepath",
                        title: "Sent, but not on the board yet",
                        detail: pagingVM.notYetOnBoard.map(\.summary).joined(separator: "; ")
                    ) { EmptyView() }
                }
                if showsPlanPrompts {
                    ForEach(pagingVM.planPrompts) { planBanner($0) }
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.sm)
        }
    }

    private func failureBanner(_ failure: ActionFailure) -> some View {
        let retrying = pagingVM.isRunning(failure.action)
        let advice = pagingVM.advice(for: failure)
        let isOwn = ownActions.contains { $0.id == failure.id }
        return BannerStrip(
            color: nil, icon: failure.outcomeUnknown ? "questionmark.circle.fill" : "exclamationmark.triangle.fill",
            title: failure.title,
            detail: "\(clockText(failure.date)) — \(failure.explanation(advice))"
        ) {
            if retrying {
                ProgressView()
            } else if advice == .retry && !isOwn {
                Button(failure.action.sendsSomething ? "Send again" : "Try again") {
                    Task { await pagingVM.retry(failure) }
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
            }

            Button { pagingVM.dismiss(failure) } label: {
                Image(systemName: "xmark")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(retrying)
            .accessibilityLabel("Dismiss")
        }
    }

    /// "10:05", and in another zone "10:05 (11:05 on this iPad)".
    private func clockText(_ date: Date) -> String {
        let time = pagingVM.clock.time(at: date).stringValue
        guard let own = pagingVM.clock.timeOnThisIPad(at: date) else { return time }
        return "\(time) (\(own.stringValue) on this iPad)"
    }

    /// "This board is 5 min old."
    static func age(of date: Date, at now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(date)) / 60
        return minutes < 1 ? "This board is not up to date" : "This board is \(minutes) min old"
    }

    private func planBanner(_ prompt: PlanPrompt) -> some View {
        let plan = "\(prompt.plan.position) at \(displayTime(prompt.plan.time))"
        return BannerStrip(
            color: .pendingOrange, icon: "calendar.badge.clock",
            title: "Is this the plan for \(plan)?",
            detail: "\(prompt.target.label) was just paged for \(prompt.plan.position), and nobody is assigned "
                + "to the plan for \(plan).",
            buttonsBelow: true
        ) {
            // assign_team has no adopt path — linking is single-controller only.
            if case .controller(let controller) = prompt.target {
                Button("Yes, link them") {
                    resolve(prompt, with: .adoptPlan(prompt.plan, by: controller, page: prompt.page))
                }
            }
            Button("No, delete the plan") { resolve(prompt, with: .cancelPlan(prompt.plan)) }
            Button("No, the plan still needs someone") { resolve(prompt, with: nil) }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }

    private func resolve(_ prompt: PlanPrompt, with action: ConsoleAction?) {
        Task { await pagingVM.resolve(prompt, with: action) }
    }
}

private struct BannerStrip<Buttons: View>: View {
    /// Nil for something that was not sent or done: strong, but without a colour of its own.
    let color: Color?
    let icon: String
    let title: String
    let detail: String
    var buttonsBelow = false
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.md) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundColor(color ?? .primary)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(title).font(.headline)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(Color.quiet)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

                if !buttonsBelow { guarded(HStack(spacing: Spacing.md) { buttons }) }
            }
            if buttonsBelow {
                // Answers with whole sentences on them: side by side if they fit.
                guarded(ViewThatFits(in: .horizontal) {
                    HStack(spacing: Spacing.lg) { buttons }
                    VStack(alignment: .leading, spacing: Spacing.md) { buttons }
                })
            }
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .background(
            (color ?? .primary).opacity(color == nil ? 0.08 : Color.roleTint),
            in: RoundedRectangle(cornerRadius: Radius.card)
        )
        .overlay {
            if color == nil {
                RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Color.primary, lineWidth: 2)
            }
        }
    }

    /// The buttons appear where something else was a moment ago.
    private func guarded(_ buttons: some View) -> some View {
        buttons.ignoresEarlyTaps()
    }
}

extension ActionFailure {
    /// The reason, then what the person should do about it now.
    func explanation(_ advice: FailureAdvice) -> String {
        switch advice {
        case .retry where outcomeUnknown:
            return reason + (boardFetchedSince
                ? " The board still shows \(action.subject) as before."
                : " The board has not refreshed since.")
        case .retry:
            return reason
        case .timePassed(let time):
            return "\(reason) \(time) has passed: check \(action.subject) before doing anything more."
        case .boardChanged:
            if let change { return "\(reason) \(change). Check before doing anything more." }
            return "\(reason) The board has changed since: check \(action.subject) before doing anything more."
        case .mayBeUndone:
            if case .page = action {
                return "\(reason) If the first try went through, it may have been cancelled since. "
                    + "Ask \(action.subject). If it's still needed, page again."
            }
            return "\(reason) If the first try went through, it may have been undone since. "
                + "Check \(action.subject). If it's still needed, do it again."
        case .useMessages:
            return reason + (outcomeUnknown
                ? " Check with \(action.subject) before sending it again from Messages."
                : " Send it again from Messages.")
        }
    }
}

extension View {
    /// Stacks the banners above a screen's content. `onConfirmed` runs when the board shows
    /// that one of the screen's own writes went through although it was reported as failed.
    func actionBanners(
        ownActions: [ConsoleAction] = [], onConfirmed: @escaping () -> Void
    ) -> some View {
        modifier(ActionBannersModifier(ownActions: ownActions, onConfirmed: onConfirmed))
    }
}

private struct ActionBannersModifier: ViewModifier {
    @EnvironmentObject var pagingVM: PagingViewModel
    let ownActions: [ConsoleAction]
    let onConfirmed: () -> Void
    @State private var bannersHeight = 0

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            ActionBanners(ownActions: ownActions).reportingHeight(to: $bannersHeight)
            // A banner that comes or goes moves everything below it.
            content.ignoresEarlyTaps(restartingOn: bannersHeight)
        }
        .onReceive(pagingVM.confirmations) { action in
            if ownActions.contains(where: { $0.id == action.id }) { onConfirmed() }
        }
    }
}

extension View {
    /// The height in whole points, for noticing that what lies below has moved.
    func reportingHeight(to height: Binding<Int>) -> some View {
        background(GeometryReader { proxy in
            Color.clear.preference(key: HeightKey.self, value: Int(proxy.size.height.rounded()))
        })
        .onPreferenceChange(HeightKey.self) { height.wrappedValue = $0 }
    }
}

private struct HeightKey: PreferenceKey {
    static var defaultValue = 0
    // The banners are several views side by side.
    static func reduce(value: inout Int, nextValue: () -> Int) { value += nextValue() }
}
