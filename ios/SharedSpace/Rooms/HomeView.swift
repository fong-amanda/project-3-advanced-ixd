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
                if active.isEmpty && shownDrafts.isEmpty {
                    emptyState
                } else {
                    LazyVStack(spacing: Space.l) {
                        // Setups saved part-way, newest first. Tapping one carries on from where it stopped.
                        ForEach(shownDrafts) { draft in draftCard(draft) }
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
        // ⋯ opens the room's options as a sheet, like the confirmation that may follow it.
        .sheet(isPresented: Binding(get: { optionsFor != nil }, set: { if !$0 { optionsFor = nil } }),
               onDismiss: runPendingOption) {
            if let room = optionsFor { optionsSheet(room) }
        }
        .undoBanner(Bindable(router).archiveUndo, text: "Room archived") { undo in
            guard let room = rooms.first(where: { $0.id == undo.roomId }) else { return }
            withMotion(reduceMotion: reduceMotion) { sync.setArchived(room, false) }
        }
        // "Draft deleted. Undo": the draft's files go only once the banner has gone.
        .undoBanner(Binding(get: { draftUndo }, set: { new in
            if new == nil { finishDeletingDraft() }
            draftUndo = new
        }), text: "Draft deleted") { undo in
            withMotion(reduceMotion: reduceMotion) { _ = hiddenDrafts.remove(undo.draftId) }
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
    /// Drafts deleted while "Draft deleted. Undo" shows.
    @State private var hiddenDrafts: Set<UUID> = []
    @State private var draftUndo: DraftUndo?

    struct DraftUndo: Equatable {
        let id = UUID()
        let draftId: UUID
    }

    private var shownDrafts: [SetupDraft] { drafts.filter { !hiddenDrafts.contains($0.id) } }

    private func deleteDraft(_ draft: SetupDraft) {
        finishDeletingDraft()
        router.archiveUndo = nil
        withMotion(reduceMotion: reduceMotion) { _ = hiddenDrafts.insert(draft.id) }
        draftUndo = DraftUndo(draftId: draft.id)
    }

    /// The banner has gone without Undo: delete the draft's files for good.
    private func finishDeletingDraft() {
        guard let undo = draftUndo, hiddenDrafts.contains(undo.draftId) else { return }
        SetupDrafts.delete(undo.draftId)
        hiddenDrafts.remove(undo.draftId)
        drafts = SetupDrafts.all()
    }

    /// A draft looks like a room card that says "Draft". Touch and hold to delete it.
    private func draftCard(_ draft: SetupDraft) -> some View {
        Button {
            router.resumeDraft = draft
            router.showNewRoom = true
        } label: {
            RoomCard(name: draft.roomName.trimmingCharacters(in: .whitespaces).isEmpty ? "New room" : draft.roomName,
                     plannedUse: "", status: "", image: SetupDrafts.firstPhoto(draft), tag: "Draft")
        }
        .buttonStyle(PressableStyle())
        .contextMenu {
            Button("Delete draft", systemImage: "trash", role: .destructive) { deleteDraft(draft) }
        }
        .accessibilityActions {
            Button("Delete draft") { deleteDraft(draft) }
        }
        .accessibilityHint("Continues setting up this room")
    }
    @State private var deleting: Room?
    @State private var leaving: Room?
    /// The room whose ⋯ options are open, and what was chosen (run once the sheet has gone).
    @State private var optionsFor: Room?
    @State private var pendingOption: (() -> Void)?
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

    /// "⋯" in the card's corner: the same choices as touch and hold, as a sheet.
    private func moreButton(_ room: Room) -> some View {
        Button { optionsFor = room } label: {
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
        .buttonStyle(.plain)
        .accessibilityLabel("Options for \(room.name)")
    }

    /// Archive (or Unarchive), then Delete for the host or Leave for the guest, then Cancel.
    private func optionsSheet(_ room: Room) -> some View {
        FittedSheet {
            Text(room.name).textRole(.screenTitle).accessibilityAddTraits(.isHeader)
            if room.archived {
                Button { choose { sync.setArchived(room, false) } } label: { Label("Unarchive", systemImage: "tray.and.arrow.up") }
                    .buttonStyle(.app(.neutral))
            } else {
                Button { choose { archive(room) } } label: { Label("Archive", systemImage: "archivebox") }
                    .buttonStyle(.app(.neutral))
            }
            if room.role(of: sync.userId) == .host {
                Button(role: .destructive) { choose { deleting = room } } label: { Label("Delete room", systemImage: "trash") }
                    .buttonStyle(.app(.destructive))
            } else {
                Button(role: .destructive) { choose { leaving = room } } label: {
                    Label("Leave room", systemImage: "rectangle.portrait.and.arrow.right")
                }
                .buttonStyle(.app(.destructive))
            }
            Button("Cancel") { optionsFor = nil }
                .buttonStyle(.app(.neutral))
        }
    }

    /// Closes the options; the choice runs after, so a confirmation can open in its place.
    private func choose(_ action: @escaping () -> Void) {
        pendingOption = action
        optionsFor = nil
    }

    private func runPendingOption() {
        let action = pendingOption
        pendingOption = nil
        action?()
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
                Text("Only hidden for you.").textRole(.hint)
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
        }
        .padding(Space.page)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fittedSheet()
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
