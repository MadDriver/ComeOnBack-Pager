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
    /// The three columns that a page fills.
    static let page = time + position + plan + spacing * 2
    static let rowHeight = BoardFit.rowHeight // minimum; rows grow with the text size
    static let spacing = Spacing.md
    /// Vertical gap between row cards.
    static let rowGap = BoardFit.rowGap

    /// What the other columns leave of the list's `width`. Titles and rows both take exactly
    /// this: left to find their own, they differ by the arrow `List` adds to a row's end.
    static func controller(in width: CGFloat, scale: CGFloat, textSize: DynamicTypeSize) -> CGFloat {
        let others = (action + time + position + plan + status) * scale + spacing * 6
        let arrow: CGFloat = textSize.isAccessibilitySize ? 44 : 22 // it grows with the text: 18, 21, at most 40
        let left = width - Spacing.md * 2 - arrow - others
        return min(max(left, controllerMin * scale), controllerMax * scale)
    }
}

private struct ControllerWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
    /// The controller column's width on the board. Nil where a row stands alone.
    var controllerWidth: CGFloat? {
        get { self[ControllerWidthKey.self] }
        set { self[ControllerWidthKey.self] = newValue }
    }
}

extension View {
    /// One line that shrinks as far as it must, for initials, names and times: a truncated
    /// one ("10:…") is worse than a small one, above all at the largest text sizes.
    func shrinksToFit() -> some View {
        lineLimit(1).minimumScaleFactor(0.2)
    }

    /// The controller column's frame, shared by the header and every row type.
    func controllerColumn() -> some View {
        modifier(ControllerColumn())
    }

    /// For the marks of a row: they grow with the text up to here, and no further, because
    /// a picture does not shrink to fit its column as text does.
    func markSize() -> some View {
        dynamicTypeSize(...DynamicTypeSize.accessibility1)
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

private struct ControllerColumn: ViewModifier {
    @Environment(\.boardScale) private var scale
    @Environment(\.controllerWidth) private var width

    func body(content: Content) -> some View {
        content.frame(
            minWidth: width ?? BoardColumns.controllerMin * scale, maxWidth: width ?? BoardColumns.controllerMax * scale,
            alignment: .leading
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
    @Environment(\.boardScale) private var scale

    var body: some View {
        HStack(spacing: BoardColumns.spacing) {
            // Height pinned: a bare `Color` is vertically flexible and would stretch this
            // header to fill the column, pushing the list to the bottom of the screen.
            Color.clear.frame(width: BoardColumns.action * scale, height: 1)
            SectionHeader("Controller").controllerColumn()
            SectionHeader("Be-back").frame(width: BoardColumns.time * scale)
            SectionHeader("Pos").frame(width: BoardColumns.position * scale)
            SectionHeader("Plan").frame(width: BoardColumns.plan * scale, alignment: .leading)
            SectionHeader("Ack").frame(width: BoardColumns.status * scale)
            Spacer(minLength: 0)
        }
        .shrinksToFit()
        // The largest size at which every title fits its column: past it each would shrink by
        // itself, and no two would look alike.
        .dynamicTypeSize(...(scale > 1 ? DynamicTypeSize.xxLarge : .xLarge))
        .accessibilityHidden(true) // every row says what its columns are
        // The rows' own inset, see `boardRowCard`.
        .padding(.horizontal, Spacing.md)
    }
}

/// What VoiceOver says for a row: all of it at once, in words, because the columns' titles are
/// read somewhere else. The row's own buttons are its actions.
enum RowSpeech {
    /// "paged for 10:20 LC2, Plan LC2"
    static func page(_ beBack: BeBack, onThisIPad: BasicTime?, plan: PlannedPosition?) -> [String] {
        [
            "paged for \(displayTime(beBack.stringValue))" + (beBack.forPosition.map { " \($0)" } ?? ", no position"),
            onThisIPad.map { "\($0.stringValue) on this iPad" },
            plan.map { "Plan \($0.position)" },
        ].compactMap { $0 }
    }

    /// Who of a team has acknowledged which half, or what both have.
    static func acknowledged(by unit: TeamUnit) -> [String] {
        let halves = [TeamHalfMarks.Half.time, .position].filter { TeamHalfMarks.areNeeded(for: unit, $0) }
        guard !halves.isEmpty else { return [unit.acknowledgement.spoken] }
        return halves.map { TeamHalfMarks(unit: unit, half: $0).spoken }
    }
}

extension View {
    func spokenAsOne(_ parts: [String?]) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
    }

    /// Only while there is somebody to call. `accessibilityActions` adds none inside a link.
    @ViewBuilder
    func reachedByPhoneAction(_ toCall: Controller?, acknowledge: @escaping (Controller) -> Void) -> some View {
        if let toCall {
            accessibilityAction(named: "Acknowledge for \(toCall.initials), reached by phone") { acknowledge(toCall) }
        } else {
            self
        }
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
                    // Two letters always fit; beside the crossed phone they would shrink.
                    .fixedSize()
                if !hasApp { NoAppMark() }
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
        // Three lines of text are as high as a row.
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([initials, name, hasApp ? nil : "no app"].compactMap { $0 }.joined(separator: ", "))
    }
}

/// Beside the initials of whoever has no app.
struct NoAppMark: View {
    var body: some View {
        Image(systemName: "iphone.slash")
            .font(.footnote.weight(.semibold))
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityLabel("no app")
    }
}

/// A team as "WM instructs HD", with a crossed phone after whoever has no app. The word
/// gives way first, so the initials stay readable in a narrow column or at a large text size.
struct TeamLabel: View {
    let unit: TeamUnit

    var body: some View {
        ViewThatFits(in: .horizontal) {
            names(joinedBy: " instructs ")
            names(joinedBy: " + ")
        }
        .shrinksToFit()
        .accessibilityLabel(spoken)
    }

    var spoken: String {
        "\(unit.ojti.initials)\(unit.ojti.registered ? "" : ", no app,") instructs \(unit.trainee.initials)"
            + (unit.trainee.registered ? "" : ", no app")
    }

    // One Text, so it shrinks as a whole instead of squeezing one of its parts.
    private func names(joinedBy word: String) -> Text {
        member(unit.ojti) + Text(word).font(.subheadline).foregroundColor(.quiet) + member(unit.trainee)
    }

    private func member(_ controller: Controller) -> Text {
        let initials = Text(controller.initials).font(.title3.weight(.bold))
        guard !controller.registered else { return initials }
        return initials + Text(" ") + Text(Image(systemName: "iphone.slash")).font(.footnote.weight(.semibold))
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
                    Image(systemName: "calendar").markSize()
                    Text(position)
                }
            } else {
                // Not a Label: in a list row that sets the words far from the picture.
                HStack(spacing: Spacing.xs) {
                    Image(systemName: "calendar")
                    Text("Plan \(position)")
                }
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundColor(.quiet)
        .shrinksToFit()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Plan \(position)")
    }
}

/// "On break 20m", in the room of the page that somebody available does not have. In words,
/// because under "Be-back" the time alone would read as when they are due.
struct TimeOnBreak: View {
    @EnvironmentObject var pagingVM: PagingViewModel
    @Environment(\.boardScale) private var scale
    let controller: Controller

    var body: some View {
        Text(controller.atTime.map { "On break \($0.relative(to: pagingVM.now()))" } ?? "")
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(Color.quiet)
            .padding(.leading, Spacing.md)
            .frame(
                width: (BoardColumns.time + BoardColumns.position + BoardColumns.plan) * scale + BoardColumns.spacing * 2,
                alignment: .leading
            )
    }
}

/// Which of a team's two has acknowledged one half of the page, the time or the position:
/// "WM", a check, "HD", an empty box. Only while they differ.
struct TeamHalfMarks: View {
    @Environment(\.boardScale) private var scale
    @Environment(\.dynamicTypeSize) private var textSize
    let unit: TeamUnit
    let half: Half
    /// In the filled box of a new position, in its colour.
    var inBox = false

    enum Half: String { case time, position }

    static func areNeeded(for unit: TeamUnit, _ half: Half) -> Bool {
        unit.hasAcknowledged(unit.ojti, half) != unit.hasAcknowledged(unit.trainee, half)
    }

    var body: some View {
        // The picture in a text does not shrink with it, so the size ends where both fit.
        Group {
            if textSize.isAccessibilitySize {
                VStack(spacing: 0) { marks }.dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            } else {
                HStack(spacing: 3) { marks }.dynamicTypeSize(...(scale > 1 ? DynamicTypeSize.xLarge : .large))
            }
        }
        .font(.caption2.weight(.bold))
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    var spoken: String {
        let one = unit.hasAcknowledged(unit.ojti, half) ? unit.ojti : unit.trainee
        return "\(half.rawValue.capitalized) acknowledged by \(one.initials) only"
    }

    @ViewBuilder
    private var marks: some View {
        mark(unit.ojti)
        mark(unit.trainee)
    }

    private func mark(_ member: Controller) -> Text {
        let done = unit.hasAcknowledged(member, half)
        return (Text(member.initials) + Text(Image(systemName: done ? "checkmark" : "square")))
            .foregroundColor(inBox ? .onPending : done ? .ackGreen : .pendingOrange)
    }
}

extension TeamUnit {
    fileprivate func hasAcknowledged(_ member: Controller, _ half: TeamHalfMarks.Half) -> Bool {
        let acknowledged = member.beBack?.acknowledgement ?? .nothing
        return half == .time ? acknowledged != .nothing : acknowledged == .all
    }
}

/// Under a page that wasn't sent, or may not have been: whom to call.
struct PageNoticeLines: View {
    @Environment(\.boardScale) private var scale
    @EnvironmentObject var pagingVM: PagingViewModel
    let people: [Controller]

    var body: some View {
        ForEach(PageNotice.all(for: people, serverTime: pagingVM.serverTime), id: \.self) { notice in
            (Text(Image(systemName: notice.sign.icon)) + Text(" \(notice.text)"))
                .font(.caption.weight(.semibold))
                .shrinksToFit()
                // The largest at which every line fits the columns above it.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .frame(width: BoardColumns.page * scale)
                .accessibilityLabel(notice.text)
        }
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
            .markSize()
            .foregroundColor(acknowledgement == .all ? .ackGreen : .pendingOrange)
            .accessibilityLabel(acknowledgement.spoken)
    }
}

/// The position a page is for. One that replaced a position the person had already
/// acknowledged is marked "New", in a filled box.
struct PagePositionLabel: View {
    @Environment(\.boardScale) private var scale
    let position: String?
    let isNew: Bool
    /// A team in which only one has acknowledged the position.
    var team: TeamUnit?

    var body: some View {
        if isNew {
            VStack(spacing: 0) {
                Text(position ?? "No position").font(.title3.weight(.semibold))
                if let team {
                    TeamHalfMarks(unit: team, half: .position, inBox: true)
                } else {
                    Text("New").font(.caption.weight(.bold))
                }
            }
            .shrinksToFit()
            .padding(.horizontal, team == nil ? Spacing.xs : 0)
            .padding(.vertical, 2)
            .frame(width: team == nil ? nil : BoardColumns.position * scale + Spacing.sm)
            .foregroundColor(.onPending)
            .background(Color.pendingOrange, in: RoundedRectangle(cornerRadius: Radius.chip))
            // Two marks need a little of the gaps beside the column.
            .padding(.horizontal, team == nil ? 0 : -Spacing.xs)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                "\(position ?? "No position"), new" + (team.map { ". \(TeamHalfMarks(unit: $0, half: .position).spoken)" } ?? "")
            )
        } else if let position {
            VStack(spacing: 0) {
                Text(position).font(.title3.weight(.semibold))
                if let team { TeamHalfMarks(unit: team, half: .position) }
            }
        } else {
            Text("No position")
                .font(.caption)
                .foregroundColor(.quiet)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
    }
}

/// The console's own acknowledgement for someone without the app, once they were reached by
/// phone: a phone in a box until then, the size of the other marks.
struct ReachedByPhoneButton: View {
    @EnvironmentObject var pagingVM: PagingViewModel
    @Environment(\.boardScale) private var scale
    let controller: Controller
    /// Under the phone, where the row does not say whom to call: a team's.
    var names = false
    /// A team's other member, and whether they have acknowledged.
    var other: Controller?

    private var action: ConsoleAction { .acknowledge(controller) }

    var body: some View {
        let acknowledging = pagingVM.isRunning(action)
        // A real Button: an `.onTapGesture` here lost the tap to the row's NavigationLink.
        Button {
            Task { await pagingVM.perform(action) }
        } label: {
            VStack(spacing: 1) {
                if acknowledging {
                    ProgressView()
                } else {
                    Image(systemName: "phone.fill")
                        .font(.footnote.weight(.semibold))
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                        // Smaller with initials under it, or it would touch the row's edges.
                        .frame(width: names ? 26 : 32, height: names ? 26 : 32)
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.chip)
                                .strokeBorder(Color.pendingOrange, lineWidth: 2)
                        )
                        .foregroundColor(.pendingOrange)
                }
                if names {
                    Text(controller.initials).font(.caption2.weight(.bold)).shrinksToFit()
                }
                if let other {
                    let done = other.beBack?.acknowledgement == .all
                    (Text(other.initials + " ") + Text(Image(systemName: done ? "checkmark" : "square")))
                        .font(.caption2.weight(.bold))
                        .foregroundColor(done ? .ackGreen : .pendingOrange)
                        .shrinksToFit()
                }
            }
            .padding(.vertical, Spacing.xs)
            .frame(width: BoardColumns.status * scale)
            .frame(minHeight: BoardColumns.rowHeight * scale)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(acknowledging)
        .accessibilityLabel(
            "Not acknowledged. Acknowledge for \(controller.initials), reached by phone"
                + (other.map { ". \($0.initials): \(($0.beBack?.acknowledgement ?? .nothing).spoken)" } ?? "")
        )
    }
}
