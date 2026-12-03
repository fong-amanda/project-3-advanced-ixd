import SwiftData
import SwiftUI

/// Room tab: what the room is, its goals and how each is going, and who can see it.
/// The host can change the goals here ("Room goals…") or add the one that's missing.
struct RoomOverviewView: View {
    let room: Room
    @Environment(SyncEngine.self) private var sync
    @Environment(RoomSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.captureConsent) private var consent
    @Query private var items: [Item]
    @Query private var designs: [Design]
    @State private var showInvite = false
    @State private var nudgeDismissed = false

    init(room: Room) {
        self.room = room
        _items = Query(Item.live(in: room.id))
        _designs = Query(Design.live(in: room.id))
    }

    private var context: RoomContext { session.context(room, userId: sync.userId) }
    private var canEdit: Bool { context.canEditRoom }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if showsInviteNudge { inviteNudge }
                if let photo = RoomPhotos.image(roomId: room.id, index: 0, revision: sync.photoRevision) {
                    Image(uiImage: photo).resizable().scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: Size.cardImageMax)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
                        .accessibilityLabel("Photo of the room")
                }

                VStack(alignment: .leading, spacing: Space.s) {
                    SectionLabel("Goals")
                    VStack(spacing: 0) {
                        ForEach(room.goals) { goal in
                            goalRow(goal)
                            if goal != room.goals.last { Hairline(inset: Space.l + Size.iconCircle + Space.m) }
                        }
                    }
                    .listGroup()
                }

                if canEdit, let missing = RoomGoal.allCases.first(where: { !room.isEnabled($0) }) {
                    addGoalCard(missing)
                }

                // Everything else about the room, as rows. For the host each one opens where it's
                // changed; a guest sees the same facts without chevrons.
                VStack(alignment: .leading, spacing: Space.s) {
                    SectionLabel("Details")
                    VStack(spacing: 0) {
                        if !room.transformLine.isEmpty {
                            detailRow("Use", room.transformLine, opens: canEdit) { session.showSettings = true }
                            Hairline(inset: Space.l)
                        }
                        detailRow("Size", "\(room.unitSystem.roomLength(Double(room.widthCm))) × \(room.unitSystem.roomLength(Double(room.lengthCm)))\(room.measured ? "" : " · estimate")",
                                  opens: canEdit) { session.showSettings = true }
                        Hairline(inset: Space.l)
                        if canEdit {
                            detailRow("Goals", room.goals.map(\.tag).joined(separator: ", "), opens: true) { session.showGoals = true }
                            Hairline(inset: Space.l)
                        }
                        detailRow("Who can see this", "", opens: true) { consent.show() }
                    }
                    .listGroup()
                }
            }
            .pagePadding()
            .padding(.bottom, Size.floatingClearance)
        }
        .pageBackground()
        .roomChrome(room)
        .inviteFlow(isPresented: $showInvite, room: room, items: items)
        .onAppear { nudgeDismissed = InviteNudge.isDismissed(room) }
    }

    private var showsInviteNudge: Bool {
        !nudgeDismissed && InviteNudge.applies(room, items: items, isHost: canEdit)
    }

    /// Things were tagged "Someone else’s" while setting up, and nobody is invited yet.
    private var inviteNudge: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(alignment: .top, spacing: Space.m) {
                IconCircle(symbol: "person.badge.plus", tone: .sage)
                Text("Some of these things belong to someone else. Invite them to decide.")
                    .textRole(.bodyStrong)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: Space.s) {
                Button { showInvite = true } label: { Label("Invite", systemImage: "paperplane") }
                    .buttonStyle(.app(.primary, size: .compact))
                Button("Not now") {
                    InviteNudge.dismiss(room)
                    withAnimation { nudgeDismissed = true }
                }
                .buttonStyle(.app(.neutral, size: .compact))
            }
        }
        .card(padding: Space.l, radius: Radius.tile)
    }

    /// "Size   11′ 2″ × 12′ 6″  ›": a fact about the room, and where it's changed.
    private func detailRow(_ label: String, _ value: String, opens: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.m) {
                Text(label).textRole(.body)
                Spacer(minLength: Space.m)
                Text(value).textRole(.secondary).multilineTextAlignment(.trailing)
                if opens { RowChevron() }
            }
            .padding(.horizontal, Space.l).padding(.vertical, Space.m)
            .frame(minHeight: Size.row)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!opens)
        .accessibilityElement(children: .combine)
    }

    /// "Sorting · 7 of 11 decided  ›": opens that goal's tab.
    private func goalRow(_ goal: RoomGoal) -> some View {
        Button { router.roomTab = goal == .sort ? .items : .plan } label: {
            HStack(spacing: Space.m) {
                IconCircle(symbol: goal.symbol, tone: goal.tone)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(goal.tag).textRole(.bodyStrong)
                    Text(RoomGoalStatus.text(goal, room: room, items: items, designs: designs, me: context.me))
                        .textRole(.secondary)
                }
                Spacer(minLength: 0)
                RowChevron()
            }
            .padding(.horizontal, Space.l).padding(.vertical, Space.m)
            .frame(minHeight: Size.row)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens \(goal == .sort ? RoomTab.items.title : RoomTab.plan.title)")
    }

    /// "Want to plan this room too? Add planning".
    private func addGoalCard(_ goal: RoomGoal) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack(spacing: Space.m) {
                IconCircle(symbol: goal.symbol, tone: goal.tone)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(goal == .plan ? "Want to plan this room too?" : "Want to sort what’s in here too?")
                        .textRole(.bodyStrong)
                    Text(goal == .plan ? "Try layouts and furniture for the room." : "Decide what stays and what goes. Nothing has to leave the room.")
                        .textRole(.secondary)
                }
            }
            Button { add(goal) } label: { Label(goal == .plan ? "Add planning" : "Add sorting", systemImage: "plus") }
                .buttonStyle(.app(.primary, size: .compact))
        }
        .card(padding: Space.l, radius: Radius.tile)
    }

    private func add(_ goal: RoomGoal) {
        switch goal {
        case .sort: room.sortEnabled = true
        case .plan: room.planEnabled = true
        }
        sync.save(room)
        router.roomTab = goal == .sort ? .items : .plan
    }
}

/// One-line status for a goal, on Home and the Room tab: "7 of 11 decided", "2 layouts".
enum RoomGoalStatus {
    static func text(_ goal: RoomGoal, room: Room, items: [Item], designs: [Design], me: Role) -> String {
        switch goal {
        case .sort:
            let mine = me == .guest ? SortRules.items(items, belongingTo: .guest) : items
            guard !mine.isEmpty else { return "Nothing listed yet" }
            let decided = mine.filter(\.isDecided).count
            return decided == mine.count ? "All \(mine.count) decided" : "\(decided) of \(mine.count) decided"
        case .plan:
            // The working plan plus saved versions; an untouched working plan doesn't count.
            let n = designs.filter { $0.locked || !$0.livePlacements.isEmpty }.count
            return n == 0 ? "No layouts yet" : "\(n) layout\(n == 1 ? "" : "s")"
        }
    }
}
