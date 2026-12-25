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
                .foregroundStyle(Color.quiet)
                .accessibilityLabel("\(count) \(count == 1 ? "row" : "rows")")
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
    /// Without the app a page reaches nobody: the console has to call them.
    var hasApp = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Spacing.xs) {
                Text(initials)
                    .font(.title3.weight(.bold))
                if !hasApp {
                    Image(systemName: "iphone.slash")
                        .font(.footnote.weight(.semibold))
                }
            }
            if let name, !name.isEmpty {
                Text(name)
                    .font(.caption)
                    .foregroundStyle(Color.quiet)
                    // A long name on one line would shrink until it can't be read.
                    .lineLimit(2)
            }
        }
        .shrinksToFit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([initials, name, hasApp ? nil : "no app"].compactMap { $0 }.joined(separator: ", "))
    }
}

/// A team as "WM instructs HD". The word gives way first, so the initials stay readable in a
/// narrow column or at a large text size.
struct TeamLabel: View {
    let unit: TeamUnit

    var body: some View {
        ViewThatFits(in: .horizontal) {
            names(joinedBy: " instructs ")
            names(joinedBy: " + ")
        }
        .shrinksToFit()
        .accessibilityLabel("\(unit.ojti.initials) instructs \(unit.trainee.initials)")
    }

    // One Text, so it shrinks as a whole instead of squeezing one of its parts.
    private func names(joinedBy word: String) -> Text {
        Text(unit.ojti.initials).font(.title3.weight(.bold))
            + Text(word).font(.subheadline).foregroundColor(.quiet)
            + Text(unit.trainee.initials).font(.title3.weight(.bold))
    }
}

/// The "Plan LC2" badge shared by the controller and team rows: this page fills a plan.
struct PlanBadge: View {
    let position: String
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        Group {
            if textSize.isAccessibilitySize {
                // No room for the word: the calendar says "plan".
                VStack(spacing: 0) {
                    Image(systemName: "calendar")
                    Text(position)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Plan \(position)")
            } else {
                Label("Plan \(position)", systemImage: "calendar")
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundColor(.quiet)
        .shrinksToFit()
    }
}

/// Whether a page is acknowledged, by shape as well as colour: an empty box while it waits,
/// a check once all of it is acknowledged. A page whose time is acknowledged but whose
/// position is new still waits; `PagePositionLabel` and the time say which half.
struct AckMark: View {
    let acknowledgement: Acknowledgement

    var body: some View {
        Image(systemName: acknowledgement == .all ? "checkmark" : "square")
            .font(.title3.weight(.bold))
            .foregroundColor(acknowledgement == .all ? .ackGreen : .pendingOrange)
            .accessibilityLabel(acknowledgement.spoken)
    }
}

extension Acknowledgement {
    var spoken: String {
        switch self {
        case .nothing: return "Not acknowledged"
        case .timeOnly: return "Time acknowledged, position new and not acknowledged"
        case .all: return "Acknowledged"
        }
    }
}

/// The position a page is for. One that replaced a position the person had already
/// acknowledged is marked "New", in a filled box.
struct PagePositionLabel: View {
    let position: String?
    let isNew: Bool

    var body: some View {
        if isNew {
            VStack(spacing: 0) {
                Text(position ?? "No position").font(.title3.weight(.semibold))
                Text("New").font(.caption.weight(.bold))
            }
            .shrinksToFit()
            .padding(.horizontal, Spacing.xs)
            .padding(.vertical, 2)
            .foregroundColor(.onPending)
            .background(Color.pendingOrange, in: RoundedRectangle(cornerRadius: Radius.chip))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(position ?? "No position"), new")
        } else if let position {
            Text(position).font(.title3.weight(.semibold))
        } else {
            Text("No position")
                .font(.caption)
                .foregroundColor(.quiet)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
    }
}
