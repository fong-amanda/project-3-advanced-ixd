import SwiftData
import SwiftUI

/// Home: your rooms. Tap one to go into it; + adds a room or joins one with a code.
struct HomeView: View {
    @Environment(SyncEngine.self) private var sync
    @Environment(Router.self) private var router
    @Query(filter: #Predicate<Room> { $0.deletedAt == nil }, sort: \Room.createdAt, order: .reverse)
    private var rooms: [Room]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                #if DEBUG
                if !sync.isShared { LocalOnlyNotice() }
                #endif
                if active.isEmpty && drafts.isEmpty {
                    emptyState
                } else {
                    LazyVStack(spacing: Space.l) {
                        // Setups saved part-way, newest first. Tapping one carries on from where it stopped.
                        ForEach(drafts) { draft in draftCard(draft) }
                        ForEach(Array(active.enumerated()), id: \.element.id) { i, room in
                            card(room, tint: Theme.roomTints[i % Theme.roomTints.count])
                        }
                    }
                }
                if !archived.isEmpty { archivedSection }
            }
            .pagePadding()
            .padding(.bottom, Size.floatingClearance)
        }
        .pageBackground()
        .roomRemoval(deleting: $deleting, leaving: $leaving)
        .undoBanner(Bindable(router).archiveUndo, text: "Room archived") { undo in
            guard let room = rooms.first(where: { $0.id == undo.roomId }) else { return }
            withMotion(reduceMotion: reduceMotion) { sync.setArchived(room, false) }
        }
        .appNavigation("Rooms", large: true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                BrandMark().frame(width: Size.brandMark, height: Size.brandMark)
                    #if DEBUG
                    .onLongPressGesture { showDesignSystem = true }
                    #endif
            }
            .plainToolbarBackground()
        }
        .floatingAction("New room") { router.showAddRoom = true }
        .onAppear { drafts = SetupDrafts.all() }
        .onChange(of: router.showNewRoom) { _, open in if !open { drafts = SetupDrafts.all() } }
        .refreshable { await sync.refresh() }
        #if DEBUG
        .fullScreenCover(isPresented: $showDesignSystem) { DesignSystemGallery() }
        .onAppear { if ProcessInfo.processInfo.arguments.contains("-designSystem") { showDesignSystem = true } }
        #endif
    }

    @State private var showDesignSystem = false
    @State private var showArchived = false
    @State private var drafts: [SetupDraft] = []

    /// A draft looks like a room card that says "Draft". Touch and hold to delete it.
    private func draftCard(_ draft: SetupDraft) -> some View {
        Button {
            router.resumeDraft = draft
            router.showNewRoom = true
        } label: {
            RoomCard(name: draft.roomName.trimmingCharacters(in: .whitespaces).isEmpty ? "New room" : draft.roomName,
                     plannedUse: "", status: "Draft", image: SetupDrafts.firstPhoto(draft))
        }
        .buttonStyle(PressableStyle())
        .contextMenu {
            Button("Delete draft", systemImage: "trash", role: .destructive) {
                SetupDrafts.delete(draft.id)
                drafts = SetupDrafts.all()
            }
        }
        .accessibilityHint("Continues setting up this room")
    }
    @State private var deleting: Room?
    @State private var leaving: Room?
    @State private var cardWidth: CGFloat = 350
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Archiving is per person: these are the rooms *you* archived.
    private var active: [Room] { rooms.filter { !$0.archived } }
    private var archived: [Room] { rooms.filter(\.archived) }

    /// A room card. Tap to open; touch and hold (or ⋯) for Archive and Delete.
    private func card(_ room: Room, tint: Tone) -> some View {
        Button { router.openRoom(room.id) } label: {
            RoomSummaryCard(room: room, me: room.role(of: sync.userId), tint: tint, reservesMenuCorner: true)
        }
        .buttonStyle(PressableStyle())
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { cardWidth = $0 }
        .contextMenu {
            menu(room)
        } preview: {
            RoomSummaryCard(room: room, me: room.role(of: sync.userId), tint: tint)
                .frame(width: cardWidth)
                .environment(sync)
        }
        .overlay(alignment: .topTrailing) { moreButton(room) }
    }

    /// "⋯" in the card's corner: the same menu as touch and hold, for people who don't know about it.
    private func moreButton(_ room: Room) -> some View {
        Menu { menu(room) } label: {
            Image(systemName: "ellipsis")
                .font(.bodyStrong)
                .dynamicTypeSize(...Size.iconTypeLimit)
                .foregroundStyle(Color.textPrimary)
                .frame(width: Size.tapTarget - Space.l, height: Size.tapTarget - Space.l)
                .background(.regularMaterial, in: Circle())
                .frame(width: Size.tapTarget, height: Size.tapTarget)
                .contentShape(Rectangle())
        }
        // Sits inside the photo tile's corner (card padding + a small inset, less the extra hit area).
        .padding(.top, Space.xl + Space.xs - Space.s)
        .padding(.trailing, Space.xl + Space.xs - Space.s)
        .accessibilityLabel("Options for \(room.name)")
    }

    /// Short labels; the explanation is in the confirmation (Delete) or the undo banner (Archive).
    @ViewBuilder private func menu(_ room: Room) -> some View {
        if room.archived {
            Button("Unarchive", systemImage: "tray.and.arrow.up") { sync.setArchived(room, false) }
        } else {
            Button("Archive", systemImage: "archivebox") { archive(room) }
        }
        if room.role(of: sync.userId) == .host {
            Button("Delete", systemImage: "trash", role: .destructive) { deleting = room }
        } else {
            Button("Leave Room", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) { leaving = room }
        }
    }

    private func archive(_ room: Room) {
        withMotion(reduceMotion: reduceMotion) { sync.setArchived(room, true) }
        router.archiveUndo = .init(roomId: room.id)
    }

    /// "Archived (2)", collapsed until tapped.
    private var archivedSection: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Button { showArchived.toggle() } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: "archivebox").accessibilityHidden(true)
                    Text("Archived (\(archived.count))").textRole(.bodyStrong)
                    Spacer()
                    Image(systemName: showArchived ? "chevron.up" : "chevron.down").accessibilityHidden(true)
                }
                .foregroundStyle(Color.iconNeutral)
                .frame(minHeight: Size.tapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(showArchived ? "Expanded" : "Collapsed")
            .accessibilityHint("Rooms you archived. Only you see them as archived.")
            if showArchived {
                Text("Only hidden for you. Everything in them is kept. To unarchive a room, tap its ⋯ button or touch and hold it.")
                    .textRole(.hint)
                LazyVStack(spacing: Space.l) {
                    ForEach(archived) { room in card(room, tint: .brown) }
                }
            }
        }
        .padding(.top, Space.l)
    }

    /// A dashed outline where the first room card will appear. Opens the same sheet as "New room".
    private var emptyState: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
        return Button { router.showAddRoom = true } label: {
            VStack(spacing: Space.s) {
                Image(systemName: "plus").font(.screenTitle)
                Text("Add your first room").font(.bodyStrong)
            }
            .foregroundStyle(Color.iconNeutral)
            .frame(maxWidth: .infinity, minHeight: Size.row * 3)
            .overlay(shape.strokeBorder(Color.outline, style: StrokeStyle(lineWidth: Stroke.regular, dash: Stroke.dashed)))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }
}

/// "Add a room": create one, or join one someone shared.
struct AddRoomSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Router.self) private var router

    var body: some View {
        // Same build as every other choice sheet: a title, then one card of rows with chevrons.
        VStack(alignment: .leading, spacing: Space.l) {
            Text("Add a room").textRole(.screenTitle).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                row("Create a room", symbol: "plus") {
                    dismiss()
                    router.showNewRoom = true
                }
                Hairline(inset: Size.iconCircle + Space.m)
                row("I’m invited", symbol: "person.2") {
                    dismiss()
                    router.joinRequest = JoinRequest(code: "")
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Space.page)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appSheet()
        .presentationDetents([.height(296)])
    }

    private func row(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.m) {
                IconCircle(symbol: symbol)
                Text(title).textRole(.bodyStrong)
                Spacer()
                RowChevron()
            }
            .padding(.vertical, Space.m)
            .frame(minHeight: Size.row + Space.l)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct LocalOnlyNotice: View {
    var body: some View {
        Label {
            Text("Sharing is off in this build, so rooms stay on this iPhone. Add your Supabase keys to Supabase.plist to sort together.")
                .font(.detail)
        } icon: {
            Image(systemName: "icloud.slash")
        }
        .foregroundStyle(Color.textSecondary)
        .card(padding: Space.xl)
    }
}
