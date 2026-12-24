//
//  BoardColumns.swift
//  ComeOnBack Pager
//
//  One set of column metrics for the AVAILABLE board so the three row types
//  (lone controller / training team / unassigned hole) line up under a single header,
//  instead of each hand-rolling its own widths and spacing.
//
//  The controller column is capped rather than flexing to fill the row, so the
//  be-back / pos / plan / ack columns sit next to the name instead of being pushed to
//  the far edge of a 13" landscape screen.
//

import SwiftUI

enum BoardColumns {
    static let action: CGFloat = 40      // leading move affordance
    static let controllerMin: CGFloat = 120
    static let controllerMax: CGFloat = 240
    static let time: CGFloat = 84        // be-back / planned time (monospaced)
    static let position: CGFloat = 64    // for-position
    static let plan: CGFloat = 110       // "plan: XX" badge
    static let status: CGFloat = 44      // ack / phone
    static let rowHeight: CGFloat = 56   // minimum; rows grow with the text size
    static let spacing = Spacing.md
    /// Vertical gap between row cards.
    static let rowGap: CGFloat = 3
}

extension View {
    /// One line that shrinks as far as it must, for initials, names and times: a truncated
    /// one ("10:…") is worse than a small one, above all at the largest text sizes.
    func shrinksToFit() -> some View {
        lineLimit(1).minimumScaleFactor(0.2)
    }

    /// The controller column's frame, shared by the header and every row type.
    func controllerColumn() -> some View {
        frame(minWidth: BoardColumns.controllerMin, maxWidth: BoardColumns.controllerMax,
              alignment: .leading)
    }

    /// Lays a board row out as a card inside a plain `List`: no separator, the neutral
    /// tile fill, and a small gap to the next row. Replaces hairline separators, which
    /// disappear on a dark kiosk screen viewed from across the room.
    func boardRowCard() -> some View {
        listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: BoardColumns.rowGap, leading: Spacing.md,
                                      bottom: BoardColumns.rowGap, trailing: Spacing.md))
            .listRowBackground(
                RoundedRectangle(cornerRadius: Radius.card)
                    .fill(Color.tileFill)
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, BoardColumns.rowGap)
            )
    }
}

/// A board side's title row: the section label plus a live count.
struct BoardSectionTitle: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: Spacing.sm) {
            SectionHeader(title)
            Text("\(count)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, Spacing.sm).padding(.vertical, 1)
                .background(Color.tileFill, in: Capsule())
            Spacer()
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.top, Spacing.md)
    }
}

/// The column header shown once above the AVAILABLE list.
struct BoardColumnHeader: View {
    var body: some View {
        HStack(spacing: BoardColumns.spacing) {
            // Height pinned: a bare `Color` is vertically flexible and would stretch this
            // header to fill the column, pushing the list to the bottom of the screen.
            Color.clear.frame(width: BoardColumns.action, height: 1)
            SectionHeader("Controller").controllerColumn()
            SectionHeader("Be-back").frame(width: BoardColumns.time)
            SectionHeader("Pos").frame(width: BoardColumns.position)
            SectionHeader("Plan").frame(width: BoardColumns.plan, alignment: .leading)
            SectionHeader("Ack").frame(width: BoardColumns.status)
            Spacer(minLength: 0)
        }
        .shrinksToFit()
        // Row content starts at the list inset (md) plus the card's own padding (md).
        .padding(.horizontal, Spacing.md * 2)
    }
}

/// Initials over the controller's full name, sized for reading across a room.
/// The name line is omitted when the payload doesn't carry one.
struct ControllerLabel: View {
    let initials: String
    let name: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(initials)
                .font(.title3.weight(.bold))
            if let name, !name.isEmpty {
                Text(name)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    // A long name on one line would shrink until it can't be read.
                    .lineLimit(2)
            }
        }
        .shrinksToFit()
    }
}

/// A team's two sets of initials. The roles and the tag give way first, so the initials
/// stay readable in a narrow column or at a large text size.
struct TeamLabel: View {
    let unit: TeamUnit

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Spacing.sm) { TeamBadge(); names(withRoles: true) }
            HStack(spacing: Spacing.sm) { TeamBadge(); names(withRoles: false) }
            names(withRoles: false)
        }
        .shrinksToFit()
    }

    // One Text, so it shrinks as a whole instead of squeezing one of its parts.
    private func names(withRoles: Bool) -> Text {
        initials(unit.ojti, role: withRoles ? "OJTI" : nil)
            + Text(" + ").foregroundColor(.secondary)
            + initials(unit.trainee, role: withRoles ? "TRN" : nil)
    }

    private func initials(_ controller: Controller, role: String?) -> Text {
        let initials = Text(controller.initials).font(.title3.weight(.bold))
        guard let role else { return initials }
        return initials + Text(" \(role)").font(.caption2).foregroundColor(.secondary).baselineOffset(4)
    }
}

/// The small "TEAM" tag shown on training-team rows (both board sides).
struct TeamBadge: View {
    var body: some View {
        Text("TEAM")
            .font(.caption2).bold()
            .padding(.horizontal, Spacing.sm).padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.22), in: Capsule())
    }
}

/// The orange "plan: XX" badge shared by the controller and team rows.
struct PlanBadge: View {
    let position: String
    var body: some View {
        Text("plan: \(position)")
            .font(.caption).bold()
            .foregroundColor(.pendingOrange)
            .shrinksToFit()
    }
}

/// Acknowledgement indicator shared by the controller + team rows: green when the
/// be-back is acknowledged, orange (pending) when it isn't — never red, which is
/// reserved for genuine danger.
struct AckIcon: View {
    let acknowledged: Bool
    var body: some View {
        Image(systemName: acknowledged ? "checkmark.circle.fill" : "clock.fill")
            .foregroundColor(acknowledged ? .ackGreen : .pendingOrange)
            .fontWeight(.semibold)
            .accessibilityLabel(acknowledged ? "Acknowledged" : "Not acknowledged")
    }
}
