//
//  ActionBanners.swift
//  ComeOnBack Pager
//
//  The one place the outcome of a write is reported: failed (red), accepted but not on the
//  board yet, and, on the board only, the question a page raises about an unassigned plan
//  (both orange). Also says when the board itself is old. Inline rather than alerts, because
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
                    title: "Board last updated \(pagingVM.clock.time(at: date).stringValue)",
                    detail: (pagingVM.clock.timeOnThisIPad(at: date).map { "\($0.stringValue) on this iPad. " } ?? "")
                        + "Others may have changed it since."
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
                    Text("\(pagingVM.failures.count - visibleLimit) more failed")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.red)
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
            color: .red, icon: "exclamationmark.triangle.fill",
            title: failure.title,
            detail: "\(clockText(failure.date)) — \(failure.explanation(advice))"
        ) {
            if retrying {
                ProgressView()
            } else if advice == .retry && !isOwn {
                Button("Retry") {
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

    /// "10:05 AM", and in another zone "10:05 AM (11:05 AM on this iPad)".
    private func clockText(_ date: Date) -> String {
        func text(in zone: TimeZone) -> String {
            var style = Date.FormatStyle(date: .omitted, time: .shortened)
            style.timeZone = zone
            return date.formatted(style)
        }
        let time = text(in: pagingVM.clock.timeZone)
        guard pagingVM.clock.timeOnThisIPad(at: date) != nil else { return time }
        return "\(time) (\(text(in: NSTimeZone.default)) on this iPad)"
    }

    private func planBanner(_ prompt: PlanPrompt) -> some View {
        BannerStrip(
            color: .pendingOrange, icon: "calendar.badge.clock",
            title: "Plan exists for \(prompt.plan.position)",
            detail: "\(prompt.target.label) was just paged for \(prompt.plan.position), and an unassigned plan for "
                + "\(prompt.plan.position) @ \(displayTime(prompt.plan.time)) exists. What should happen to the plan?"
        ) {
            // assign_team has no adopt path — linking is single-controller only.
            if case .controller(let controller) = prompt.target {
                Button("Link the page to it") {
                    resolve(prompt, with: .adoptPlan(prompt.plan, by: controller, page: prompt.page))
                }
            }
            Button("Delete the plan", role: .destructive) { resolve(prompt, with: .cancelPlan(prompt.plan)) }
            Button("Keep both") { resolve(prompt, with: nil) }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }

    private func resolve(_ prompt: PlanPrompt, with action: ConsoleAction?) {
        Task { await pagingVM.resolve(prompt, with: action) }
    }
}

private struct BannerStrip<Buttons: View>: View {
    let color: Color
    let icon: String
    let title: String
    let detail: String
    @ViewBuilder let buttons: Buttons

    var body: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundColor(color)

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)

            buttons
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .background(color.opacity(Color.roleTint), in: RoundedRectangle(cornerRadius: Radius.card))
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

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            ActionBanners(ownActions: ownActions)
            content
        }
        .onReceive(pagingVM.confirmations) { action in
            if ownActions.contains(where: { $0.id == action.id }) { onConfirmed() }
        }
    }
}
