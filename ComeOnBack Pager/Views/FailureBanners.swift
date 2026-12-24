//
//  FailureBanners.swift
//  ComeOnBack Pager
//
//  The one way a failed write is shown: a red strip at the top of the board and of every
//  screen that writes. Inline rather than an alert, because an alert raised by the board
//  cannot appear over a full-screen cover and only one can show at a time.
//

import SwiftUI

struct FailureBanners: View {
    @EnvironmentObject var pagingVM: PagingViewModel

    /// What this screen's own buttons do. Those banners have no Retry: the button sends
    /// the current selection, which may have changed since the attempt that failed.
    var ownActions: [ConsoleAction] = []

    private let visibleLimit = 3

    var body: some View {
        if !pagingVM.failures.isEmpty {
            VStack(spacing: Spacing.sm) {
                ForEach(pagingVM.failures.prefix(visibleLimit)) { failure in
                    banner(failure)
                }
                if pagingVM.failures.count > visibleLimit {
                    Text("\(pagingVM.failures.count - visibleLimit) more failed")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(.red)
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.sm)
        }
    }

    private func banner(_ failure: ActionFailure) -> some View {
        let retrying = pagingVM.isRunning(failure.action)
        return HStack(spacing: Spacing.md) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundColor(.red)

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(failure.title).font(.headline)
                Text("\(failure.date.formatted(date: .omitted, time: .shortened)) — \(failure.detail)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)

            if retrying {
                ProgressView()
            } else if !ownActions.contains(where: { $0.id == failure.id }) {
                Button("Retry") {
                    Task { await pagingVM.perform(failure.action) }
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
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .background(Color.failureFill, in: RoundedRectangle(cornerRadius: Radius.card))
    }
}

extension View {
    /// Stacks the failure banners above a screen's content.
    func failureBanners(ownActions: [ConsoleAction] = []) -> some View {
        VStack(spacing: 0) {
            FailureBanners(ownActions: ownActions)
            self
        }
    }
}
