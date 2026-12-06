import PhotosUI
import SwiftData
import SwiftUI

/// Items tab. The room photo with numbered pins on top, then one list split into
/// "For you to decide", "Waiting for Alex" and "Decided". The invited person starts on
/// one-at-a-time cards. Works solo, and without any photo.
struct ItemsView: View {
    let room: Room
    @Environment(SyncEngine.self) private var sync
    @Environment(RoomSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.captureConsent) private var consent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var items: [Item]

    @State private var view: Bucket = .needs
    @State private var filter = ItemFilter()
    @State private var showFilter = false
    @State private var showAddItems = false
    @State private var showInvite = false
    @State private var stage: Stage = .photo
    @State private var photoIndex = 0
    @State private var selectedId: UUID?
    @State private var detailItem: Item?
    @State private var selecting = false
    @State private var selectedIds: Set<UUID> = []
    @State private var cards: Bool?
    @State private var skipped: [UUID] = []
    @State private var showSummary = false
    @State private var showZoom = false
    @State private var findIn: PhotoToSearch?
    /// Rows opened one at a time with their chevron.
    @State private var expanded: Set<UUID> = []
    /// Rows closed by hand while "Expand all" is on.
    @State private var collapsed: Set<UUID> = []
    /// Where each thing sits, fixed when the list is grouped. A decision changes a row's tag,
    /// never its place: things move to "Decided" only when the person comes back to Sort,
    /// changes tab or filter, or pulls to refresh.
    @State private var arrangement: Arrangement?
    /// "Hide decided": decided here and still on screen, until the person moves on from them.
    @State private var pendingHide: Set<UUID> = []
    /// "Hide decided": moved on from, so hidden until the next regroup.
    @State private var movedOn: Set<UUID> = []
    /// Fading out before they're taken out of the list.
    @State private var fading: Set<UUID> = []
    /// The decision just made, for "Marked “Keep”. Undo".
    @State private var decisionBanner: DecisionUndo?
    /// Row positions on screen, so changes above or inside a row don't move the rows being read.
    @State private var frames = RowFrames()

    private struct PhotoToSearch: Identifiable {
        let id = UUID()
        let index: Int
        let image: UIImage
    }

    enum Bucket: Hashable { case needs, waiting, decided }

    private struct Arrangement {
        var order: [UUID: Int] = [:]
        var bucket: [UUID: Bucket] = [:]
        /// Passed the filter when grouped, so a decision never drops a row from a filtered list.
        var passes: Set<UUID> = []
    }
    enum Stage: Hashable { case photo, model }

    init(room: Room) {
        self.room = room
        _items = Query(Item.live(in: room.id))
    }

    private var context: RoomContext { session.context(room, userId: sync.userId) }
    private var me: Role { context.me }
    private var photos: [Int] { RoomPhotos.available(room, revision: sync.photoRevision) }
    private var queue: [Item] { SortRules.queue(items, me: me, in: room, skipped: skipped) }
    /// The invited person starts on cards when something needs them.
    private var showingCards: Bool { (cards ?? (me == .guest)) && !queue.isEmpty }
    /// Things this person answers for (the summary counts these).
    private var relevant: [Item] { me == .guest ? SortRules.items(items, belongingTo: .guest) : items }
    private var openCount: Int { relevant.filter { !$0.isDecided }.count }

    var body: some View {
        Group {
            if items.isEmpty && photos.isEmpty {
                emptyState
            } else if showingCards {
                SortCardsView(room: room, queue: queue, total: cardTotal, me: me, readOnly: context.readOnly,
                              skipped: $skipped)
            } else {
                list
            }
        }
        .pageBackground()
        .roomChrome(room) {
            if !queue.isEmpty {
                Button {
                    withMotion(reduceMotion: reduceMotion, fade: true) { cards = !showingCards }
                } label: {
                    ToolbarIcon(symbol: showingCards ? "list.bullet" : "rectangle.stack")
                }
                .accessibilityLabel(showingCards ? "Show as a list" : "One at a time")
            }
        }
        .sheet(item: $detailItem) { item in ItemDetailSheet(item: item, room: room) }
        #if DEBUG
        .task {
            guard DemoData.openItemSheet else { return }
            try? await Task.sleep(for: .milliseconds(600))
            detailItem = items.first { !$0.isDecided } ?? items.first
        }
        .task {
            if DemoData.expandAllItems { session.expandAllItems = true }
            if DemoData.scrollList {
                try? await Task.sleep(for: .milliseconds(800))
                selectedId = items.sorted { SortRules.rank($0, me: me, in: room) < SortRules.rank($1, me: me, in: room) }.first?.id
            }
        }
        .task {
            guard DemoData.openFindThings else { return }
            try? await Task.sleep(for: .milliseconds(600))
            if let image = RoomPhotos.image(roomId: room.id, index: 0, revision: sync.photoRevision) {
                findIn = PhotoToSearch(index: 0, image: image)
            }
        }
        #endif
        .sheet(isPresented: $showFilter) { FilterSheet(room: room, me: me, filter: $filter) }
        .inviteFlow(isPresented: $showInvite, room: room, items: Array(items))
        .sheet(isPresented: $showSummary) {
            SortSummarySheet(items: relevant, room: room, me: me) { router.roomTab = room.planEnabled ? .plan : .room }
        }
        .sheet(item: $findIn) { target in
            DetectionReviewSheet(image: target.image, existing: existingThings(on: target.index),
                                 ownerChoices: ownerChoices, defaultOwner: SortActions.defaultOwner(in: room, items: Array(items))) { chosen, owner in
                addSuggestions(chosen, photo: target.index, owner: owner)
            }
        }
        .fullScreenCover(isPresented: $showZoom) { PhotoZoomView(room: room, photo: photoIndex, items: items) }
        .onChange(of: openCount) { old, new in
            if old > 0 && new == 0 && !relevant.isEmpty { showSummary = true }
        }
        .onChange(of: session.previewAsGuest) { cards = nil; skipped = [] }
    }

    private var cardTotal: Int {
        items.filter { SortRules.canDecide($0, as: me, in: room) || $0.askTo == me }.count
    }

    // MARK: List

    private var list: some View {
        // Grouped and ordered as of the last regroup; things added since go at the end of their group.
        let arr = arrangement ?? makeArrangement()
        let ordered = items.enumerated().sorted { a, b in
            let ka = arr.order[a.element.id] ?? Int.max, kb = arr.order[b.element.id] ?? Int.max
            return ka != kb ? ka < kb : a.offset < b.offset
        }.map(\.element)
        let sets = Dictionary(grouping: ordered) { arr.bucket[$0.id] ?? liveBucket($0) }
        let matching = (sets[view] ?? []).filter { item in
            arr.order[item.id] == nil ? filter.passes(item, me: me) : arr.passes.contains(item.id)
        }
        let shown = matching.filter { !isHidden($0) }
        let numbers = pinNumbers

        // A List (not a ScrollView) so rows get the system's swipe actions. Everything above the
        // things is one plain row; the things are an inset group, like the rest of the app.
        return ScrollViewReader { proxy in
            List {
                Section {
                    listHeader(sets: sets, matching: matching.count, numbers: numbers)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                Section {
                    if shown.isEmpty {
                        Text(emptyText)
                            .textRole(.secondary)
                            .frame(maxWidth: .infinity, minHeight: Size.row, alignment: .leading)
                            .listRowInsets(EdgeInsets(top: 0, leading: Space.l, bottom: 0, trailing: Space.l))
                            .listRowBackground(Color.surface)
                    }
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, item in
                        // No .id(): the ForEach's own identity (item.id) is what scrollTo finds.
                        let next = index + 1 < shown.count ? shown[index + 1].id : nil
                        row(item, number: numbers[item.id], next: next)
                        if canChoose && !selecting && isExpanded(item.id) {
                            choicesRow(item, next: next)
                        }
                    }
                }
                if context.canEditRoom && !selecting {
                    Section {
                        Button { session.addItem = AddItemRequest() } label: { Label("Add something", systemImage: "plus") }
                            .buttonStyle(.app(.primary, size: .compact))
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                    }
                }
                // Same as the "Everything's decided" sheet's button, for when that sheet was closed.
                if !relevant.isEmpty && openCount == 0 && !selecting {
                    Section {
                        VStack(spacing: Space.s) {
                            Text("Everything’s decided. Objects you’re keeping stay in the room; the rest are taken out of it.")
                                .textRole(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button { router.roomTab = room.planEnabled ? .plan : .room } label: {
                                Label("See the room", systemImage: "cube")
                            }
                            .buttonStyle(.app)
                        }
                        .padding(.vertical, Space.s)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .listSectionSpacing(Space.m)
            .contentMargins(.horizontal, Space.page, for: .scrollContent)
            .environment(\.defaultMinListRowHeight, 0)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.viewport = $0 }
            .onScrollPhaseChange { _, phase in
                if phase == .idle { hideScrolledAway() }
            }
            .refreshable {
                await sync.refresh()
                regroup()
            }
            .onChange(of: selectedId) { _, id in
                if let id { withMotion(reduceMotion: reduceMotion) { proxy.scrollTo(id, anchor: .center) } }
            }
            .onChange(of: view) { regroup(); expanded = []; collapsed = [] }
            .onChange(of: filter) { regroup() }
            // Whose a thing is decides its group, so a new owner (chosen here or on the other phone)
            // moves it at once. Decisions still leave rows in place until the next regroup.
            .onChange(of: owners) { old, new in
                if old.contains(where: { id, owner in new[id].map { $0 != owner } ?? false }) { regroup() }
            }
        }
        // Back on Sort (from another tab or the cards): group things by where they are now.
        .onAppear {
            regroup()
            sync.lastDecision = nil
        }
        .onChange(of: sync.lastDecision) { _, record in
            // Wait for the item sheet to close, so the banner and highlight are seen.
            if let record, detailItem == nil { decided(record) }
        }
        .onChange(of: detailItem?.id) { _, now in
            if now == nil, let record = sync.lastDecision { decided(record) }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting {
                AdaptiveStack(spacing: Space.s) {
                    Button {
                        for item in items where selectedIds.contains(item.id) && !item.isDecided {
                            SortActions.ask(about: item, as: me, sync: sync)
                        }
                        let n = selectedIds.count
                        selecting = false
                        selectedIds = []
                        sync.activity = ActivityEvent(text: "Asked \(room.name(of: me.other)) about \(n)", symbol: "text.bubble", status: nil)
                    } label: {
                        Label("Ask \(room.name(of: me.other))\(selectedIds.isEmpty ? "" : " about \(selectedIds.count)")", systemImage: "text.bubble")
                    }
                    .buttonStyle(.app)
                    // Several things at once: whose they are (after a photo or scan added them all to one person).
                    Menu {
                        ForEach(ownerChoices.indices, id: \.self) { i in let choice = ownerChoices[i]
                            Button(choice.owner == .shared ? "Make them shared" : choice.owner == Owner(me) ? "Make them mine" : "Make them \(choice.title)") {
                                setOwner(choice.owner)
                            }
                        }
                    } label: {
                        Label("Change owner", systemImage: "person.2")
                    }
                    .buttonStyle(.app(.neutral))
                    .accessibilityLabel("Change owner of \(selectedIds.count) selected")
                }
                .disabled(selectedIds.isEmpty)
                .padding(.horizontal, Space.page).padding(.vertical, Space.s)
                .barBackground()
            }
        }
        .undoBanner($decisionBanner, text: decisionBanner?.text ?? "", calm: true) { record in
            guard let item = items.first(where: { $0.id == record.itemId }) else { return }
            withMotion(Motion.subtleFade, reduceMotion: reduceMotion) { SortActions.undo(record, for: item, sync: sync) }
        }
    }

    /// Everything above the things: photos, the photo or 3D view, the tabs and the filter row.
    private func listHeader(sets: [Bucket: [Item]], matching: Int, numbers: [UUID: Int]) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            if !photos.isEmpty { photoBar }
            AdaptiveStack {
                Text(selecting ? "\(selectedIds.count) selected" : "\(items.count) object\(items.count == 1 ? "" : "s")")
                    .textRole(.secondary)
                Spacer()
                if context.canEditRoom && room.hasGuest {
                    Button(selecting ? "Cancel" : "Select") { selecting.toggle(); selectedIds = [] }
                        .buttonStyle(.app(.primary, size: .compact))
                        .fixedSize()
                }
                ChipPicker(options: [.init(value: Stage.photo, title: "Photo"), .init(value: Stage.model, title: "3D view")],
                           selection: $stage, accessibilityLabel: "Show")
                    .fixedSize(horizontal: true, vertical: false)
            }
            stageView(numbers: numbers)
            if context.canEditRoom && stage == .photo && !photos.isEmpty && items.contains(where: \.hasPin) {
                Text("If a number is on the wrong object, drag it onto the right one.")
                    .textRole(.hint)
            }
            if context.canEditRoom && stage == .photo && !photos.isEmpty { findThings }

            progress

            ChipPicker(options: [
                .init(value: Bucket.needs, title: "For you to decide", count: sets[.needs]?.count),
                .init(value: Bucket.waiting, title: room.hasGuest ? "Waiting for \(room.name(of: me.other))" : SortRules.notSharedYet,
                      count: sets[.waiting]?.count),
                .init(value: Bucket.decided, title: "Decided", count: sets[.decided]?.count),
            ], selection: $view, accessibilityLabel: "Items")

            AdaptiveStack {
                Text("\(matching) of \(sets[view]?.count ?? 0)\(filter.isActive ? ", filtered" : "")")
                    .textRole(.secondary)
                Spacer()
                if canChoose && !selecting {
                    Button { toggleExpandAll() } label: {
                        Label(expandAll ? "Collapse all" : "Expand all",
                              systemImage: expandAll ? "rectangle.compress.vertical" : "rectangle.expand.vertical")
                            // The new label appears at once; only the rows animate.
                            .transaction { $0.animation = nil }
                    }
                    .buttonStyle(.app(.neutral, size: .compact, width: .hug))
                    .lineLimit(1)
                    .layoutPriority(1)
                    .accessibilityLabel(expandAll ? "Collapse all items" : "Expand all items")
                }
                Button { showFilter = true } label: {
                    Label(filter.isActive ? "Filter on" : "Filter", systemImage: "line.3.horizontal.decrease")
                }
                .buttonStyle(.app(.primary, size: .compact, width: .hug))
                .lineLimit(1)
                .layoutPriority(1)
            }
            if view == .waiting && canInvite && (sets[.waiting] ?? []).contains(where: { SortRules.needsInvite($0, room: room) }) {
                inviteToDecide("These belong to someone else.")
            }
        }
        .padding(.vertical, Space.m)
        // Inside the list, so it can find the list's scroll view (to hold rows still).
        .background { ScrollViewFinder { frames.scrollView = $0 } }
    }

    /// "7 of 11 decided", live, with "Hide decided". Counts change; the list below doesn't move.
    private var progress: some View {
        let counts = SortProgress(relevant)
        return VStack(alignment: .leading, spacing: Space.s) {
            AdaptiveStack {
                Text("\(counts.decided) of \(counts.total) decided")
                    .font(.bodyStrong).foregroundStyle(Color.textPrimary)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : Motion.subtleFade, value: counts.decided)
                Spacer()
                if view != .decided && !selecting {
                    Toggle("Hide decided", isOn: Binding(get: { session.hideDecidedItems }, set: setHideDecided))
                        .toggleStyle(.app)
                        .font(.bodyStrong).foregroundStyle(Color.textPrimary)
                        .fixedSize()
                        .frame(minHeight: Size.tapTarget)
                }
            }
            ProgressBar(value: counts.total > 0 ? Double(counts.decided) / Double(counts.total) : 0)
                .accessibilityLabel("Decided")
                .accessibilityValue("\(counts.decided) of \(counts.total)")
        }
    }

    private var emptyText: String {
        if session.hideDecidedItems && view != .decided && (arrangement?.bucket.values.contains(view) ?? false) {
            return "Decided objects are hidden"
        }
        if filter.isActive { return "Nothing matches these filters" }
        switch view {
        case .needs: return "Nothing needs you right now"
        case .waiting: return room.hasGuest ? "Nothing waiting on \(room.name(of: me.other))" : "Nothing waiting"
        case .decided: return "Nothing decided yet"
        }
    }

    // MARK: Rows

    /// Decisions (or suggestions) can be made from the list; not while previewing a joined guest.
    private var canChoose: Bool { !context.readOnly }
    private var expandAll: Bool { session.expandAllItems }

    private func isExpanded(_ id: UUID) -> Bool {
        expandAll ? !collapsed.contains(id) : expanded.contains(id)
    }

    /// One thing: tap the name or photo for its sheet; the chevron opens the decision buttons in place.
    private func row(_ item: Item, number: Int?, next: UUID?) -> some View {
        let open = canChoose && !selecting && isExpanded(item.id)
        let canDelete = !selecting && SortActions.canRemove(item, context: context)
        return HStack(spacing: 0) {
                Button {
                    if selecting {
                        if selectedIds.contains(item.id) { selectedIds.remove(item.id) } else { selectedIds.insert(item.id) }
                    } else {
                        selectedId = item.id
                        detailItem = item
                    }
                } label: {
                    ItemRow(item: item, room: room, me: me, number: number,
                            selection: selecting ? selectedIds.contains(item.id) : nil,
                            showsChevron: !canChoose)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(selecting && item.isDecided)
                .accessibilityHint(selecting ? "" : "Opens notes, details and owner")
                .accessibilityActions {
                    if canDelete { Button("Delete", role: .destructive) { delete(item) } }
                }
                if canChoose && !selecting {
                    Button { toggle(item.id, next: next) } label: {
                        Image(systemName: "chevron.down")
                            .font(.detailStrong)
                            .foregroundStyle(Color.iconNeutral)
                            .rotationEffect(.degrees(open ? 180 : 0))
                            .frame(width: Size.tapTarget, height: Size.tapTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(open ? "Hide choices for \(item.name)" : "Show choices for \(item.name)")
                }
        }
        .padding(.leading, Space.l)
        .padding(.trailing, Space.s)
        .opacity(fading.contains(item.id) ? 0 : 1)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.rows[item.id] = $0 }
        .background(alignment: .topLeading) { RowMarker(id: item.id, frames: frames).frame(width: 1, height: 1) }
        .onDisappear { frames.rows[item.id] = nil }
        .listRowInsets(EdgeInsets())
        .listRowBackground(Group { if selectedId == item.id && !selecting { Tone.sage.fill } else { Color.surface } })
        .listRowSeparatorTint(Color.outline)
        // Its decision buttons are the next row, part of the same block.
        .listRowSeparator(open ? .hidden : .automatic, edges: .bottom)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if canDelete {
                Button(role: .destructive) { delete(item) } label: { Label("Delete", systemImage: "trash") }
            }
        }
        .contextMenu {
            if !selecting && canChoose {
                let can = SortRules.canDecide(item, as: me, in: room)
                ForEach(can ? ItemStatus.decisions : ItemStatus.suggestions, id: \.self) { status in
                    Button(can ? status.shortLabel : "Suggest: \(status.shortLabel)", systemImage: status.icon) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withMotion(Motion.subtleFade, reduceMotion: reduceMotion) {
                            SortActions.choose(status, for: item, as: me, in: room, sync: sync)
                        }
                    }
                }
            }
            if canDelete {
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) { delete(item) }
            }
        }
    }

    /// An open row's decision buttons, as their own list row right under it. Opening a row inserts
    /// this row, which the list animates natively: it fades in and the rows below slide down,
    /// while the thing's own row never changes size.
    private func choicesRow(_ item: Item, next: UUID?) -> some View {
        choices(item, next: next)
            .padding(.leading, Space.l)
            .padding(.trailing, Space.s)
            .padding(.bottom, Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(fading.contains(item.id) ? 0 : 1)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Group { if selectedId == item.id && !selecting { Tone.sage.fill } else { Color.surface } })
            .listRowSeparator(.hidden, edges: .top)
            .listRowSeparatorTint(Color.outline)
    }

    /// The five decisions (or "Suggest" versions when it's the other person's thing), in place.
    private func choices(_ item: Item, next: UUID?) -> some View {
        let deciding = SortRules.canDecide(item, as: me, in: room)
        let owner = item.owner.role.map { room.name(of: $0) } ?? room.name(of: me.other)
        let waitsForInvite = SortRules.needsInvite(item, room: room)
        return VStack(alignment: .leading, spacing: Space.s) {
            Text(deciding ? "Your decision" : waitsForInvite ? "Your suggestion" : "Suggest to \(owner)").textRole(.label)
            // Choosing changes only the button and the row's tag: the row stays open, in place.
            DecisionButtons(item: item, room: room, me: me)
            if waitsForInvite && canInvite {
                inviteToDecide("It’s someone else’s to decide.")
            } else if !deciding {
                Text("It’s \(owner)’s to decide. They’ll see your suggestion.").textRole(.hint)
            }
        }
        .padding(.trailing, Space.s)
    }

    /// The host, before anyone is invited (not while previewing the guest's view).
    private var canInvite: Bool { context.canEditRoom && !room.hasGuest }

    /// "These belong to someone else. Invite to decide": opens the invite.
    private func inviteToDecide(_ lead: String) -> some View {
        HStack(spacing: Space.xs) {
            Text(lead).textRole(.hint)
            Button("Invite to decide") { showInvite = true }
                .font(.detailStrong)
                .foregroundStyle(Color.accent)
                .frame(minHeight: Size.tapTarget)
                .buttonStyle(.plain)
        }
    }

    /// Opens or closes one row with a gentle height change. Nothing above it changes, so the row
    /// tapped stays where it is and only the rows below it move.
    private func toggle(_ id: UUID, next: UUID?) {
        let closing = isExpanded(id)
        withMotion(Motion.subtle, reduceMotion: reduceMotion) {
            if expandAll {
                if collapsed.contains(id) { collapsed.remove(id) } else { collapsed.insert(id) }
            } else {
                if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
            }
        }
        // Hide decided: closing a decided row, or opening another, is moving on.
        if closing {
            if pendingHide.contains(id) { hide([id], keeping: next) }
        } else {
            hide(pendingHide.subtracting([id]), keeping: id)
        }
    }

    /// Every row opens (or closes) together, in one short animation. The button is above every
    /// row, so no row above the screen changes size and the rows on screen stay where they are.
    private func toggleExpandAll() {
        withMotion(Motion.subtle, reduceMotion: reduceMotion) {
            session.expandAllItems.toggle()
            expanded = []
            collapsed = []
        }
    }

    /// Any decision made on this phone (list, long-press menu or item sheet): highlight, Undo banner,
    /// and, with "Hide decided" on, the previous decided rows go now that the person has moved on.
    private func decided(_ record: DecisionUndo) {
        sync.lastDecision = nil
        decisionBanner = record
        if session.hideDecidedItems {
            hide(pendingHide.subtracting([record.itemId]), keeping: record.itemId)
            pendingHide.insert(record.itemId)
        }
    }

    private func delete(_ item: Item) {
        withMotion(Motion.subtle, reduceMotion: reduceMotion) {
            SortActions.remove(item, sync: sync)
        }
        expanded.remove(item.id)
        collapsed.remove(item.id)
        pendingHide.remove(item.id)
        if selectedId == item.id { selectedId = nil }
        decisionBanner = nil
    }

    // MARK: Stable list

    private func liveBucket(_ item: Item) -> Bucket {
        switch SortRules.rank(item, me: me, in: room) {
        case ...1: .needs
        case 2: .waiting
        default: .decided
        }
    }

    private func makeArrangement() -> Arrangement {
        let ranked = items.enumerated().sorted { a, b in
            let ra = SortRules.rank(a.element, me: me, in: room), rb = SortRules.rank(b.element, me: me, in: room)
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
        var arr = Arrangement()
        for (i, item) in ranked.enumerated() {
            arr.order[item.id] = i
            arr.bucket[item.id] = liveBucket(item)
            if filter.passes(item, me: me) { arr.passes.insert(item.id) }
        }
        return arr
    }

    /// Puts things in their groups as they are now. Only on a tab, filter or Sort change, or a pull.
    private var owners: [UUID: String] { Dictionary(items.map { ($0.id, $0.ownerRaw) }, uniquingKeysWith: { a, _ in a }) }

    private func regroup() {
        arrangement = makeArrangement()
        pendingHide = []
        movedOn = []
        fading = []
    }

    private func isHidden(_ item: Item) -> Bool {
        session.hideDecidedItems && view != .decided && item.isDecided && movedOn.contains(item.id)
    }

    private func setHideDecided(_ on: Bool) {
        let first = firstVisibleRow(excluding: [])
        if on {
            // Turned on by hand: what's already decided goes now, the rows on screen stay put.
            let decided = Set(items.filter(\.isDecided).map(\.id))
            keepInPlace(first.flatMap { decided.contains($0) ? nil : $0 }) {
                session.hideDecidedItems = true
                movedOn.formUnion(decided)
            }
        } else {
            keepInPlace(first) {
                session.hideDecidedItems = false
                movedOn = []
                pendingHide = []
            }
        }
    }

    /// Fades decided rows out, then takes them out of the list without moving `keeping` on screen.
    private func hide(_ ids: Set<UUID>, keeping anchor: UUID?) {
        guard !ids.isEmpty else { return }
        pendingHide.subtract(ids)
        withMotion(Motion.subtle, reduceMotion: reduceMotion) { fading.formUnion(ids) }
        Task { @MainActor in
            if !reduceMotion { try? await Task.sleep(for: .milliseconds(220)) }
            keepInPlace(anchor ?? firstVisibleRow(excluding: ids)) {
                movedOn.formUnion(ids)
                fading.subtract(ids)
            }
        }
    }

    /// Hide decided: rows decided here and then scrolled off screen go once scrolling stops.
    private func hideScrolledAway() {
        let gone = pendingHide.filter { !frames.isVisible($0) }
        guard !gone.isEmpty else { return }
        pendingHide.subtract(gone)
        keepInPlace(firstVisibleRow(excluding: gone)) { movedOn.formUnion(gone) }
    }

    private func firstVisibleRow(excluding: Set<UUID>) -> UUID? {
        frames.rows.filter { !excluding.contains($0.key) && $0.value.minY >= frames.viewport.minY && frames.isVisible($0.key) }
            .min { $0.value.minY < $1.value.minY }?.key
    }

    /// Makes a change to the list without the row `anchor` moving on screen: the list scrolls by
    /// however far the change would have moved it, in the same frame.
    private func keepInPlace(_ anchor: UUID?, _ change: () -> Void) {
        if let anchor { frames.hold(anchor) }
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t, change)
    }

    // MARK: Photo and plan

    /// Items with a pin get a number, in list order; the same number is on the photo and the row.
    private var pinNumbers: [UUID: Int] {
        Dictionary(uniqueKeysWithValues: items.filter(\.hasPin).enumerated().map { ($1.id, $0 + 1) })
    }

    /// "Find things in this photo": optional, on-device suggestions for the photo on screen.
    private var findThings: some View {
        let shown = photos.contains(photoIndex) ? photoIndex : (photos.first ?? 0)
        return VStack(alignment: .leading, spacing: Space.xs) {
            Button {
                if let image = RoomPhotos.image(roomId: room.id, index: shown, revision: sync.photoRevision) {
                    findIn = PhotoToSearch(index: shown, image: image)
                }
            } label: {
                Label("Find objects in this photo", systemImage: "sparkle.magnifyingglass")
            }
            .buttonStyle(.app(.neutral, size: .compact, width: .hug))
            .accessibilityHint("Suggests objects to add. You check each one first.")
            Text(DetectionReviewSheet.privacyNote).textRole(.hint)
        }
    }

    /// Select mode: hands the selected things to one person (or both). A thing's decision belongs to
    /// its owner, so changing the owner clears it, as it does in the item sheet.
    private func setOwner(_ owner: Owner) {
        let chosen = items.filter { selectedIds.contains($0.id) }
        for item in chosen { SortActions.setOwner(owner, for: item, sync: sync) }
        selecting = false
        selectedIds = []
        let whose = owner == .shared ? "shared" : owner == Owner(me) ? "yours" : "\(room.name(of: me.other))’s"
        sync.activity = ActivityEvent(text: "\(chosen.count) \(chosen.count == 1 ? "object is" : "objects are") now \(whose)", symbol: "person.2", status: nil)
    }

    /// "Whose are these?" when things are added in bulk. Only once there's a second person.
    private var ownerChoices: [(owner: Owner, title: String)] {
        guard room.hasGuest else { return [] }
        let other = room.name(of: me.other)
        return [(Owner(me.other), "\(other)’s"), (Owner(me), "Mine"), (.shared, "Both")]
    }

    private func existingThings(on photo: Int) -> [ExistingThing] {
        items.map {
            ExistingThing(id: $0.id, name: $0.name, category: $0.category, pin: $0.pin(on: photo),
                          scanned: $0.source == .scanned, pinnedAnywhere: $0.hasPin)
        }
    }

    /// Confirmed suggestions: a scanned match gets its number on the photo; anything else is added.
    private func addSuggestions(_ chosen: [DetectionSuggestion], photo: Int, owner: Owner) {
        guard !chosen.isEmpty else { return }
        var all = Array(items)
        var added = 0, linked = 0
        for s in chosen {
            if let match = s.match, let item = all.first(where: { $0.id == match.id }) {
                if item.name != s.name { item.name = s.name }
                SortActions.setPin(s.pin, photo: photo, for: item, sync: sync)
                linked += 1
            } else {
                all.append(SortActions.addItem(name: s.name, category: s.category, owner: owner, pin: s.pin, photo: photo,
                                               to: room, existing: all, sync: sync))
                added += 1
            }
        }
        photoIndex = photo
        let parts = [added > 0 ? "Added \(added) \(added == 1 ? "object" : "objects")" : nil,
                     linked > 0 ? "numbered \(linked) from your scan" : nil].compactMap { $0 }
        let text = parts.joined(separator: ", ")
        sync.activity = ActivityEvent(text: text.prefix(1).uppercased() + text.dropFirst(), symbol: "checkmark", status: nil)
    }

    private var photoBar: some View {
        AdaptiveStack(spacing: Space.m) {
            if photos.count > 1 {
                ChipPicker(options: photos.map { .init(value: $0, title: "Photo \($0 + 1)") },
                           selection: Binding(get: { photoIndex }, set: { photoIndex = $0; selectedId = nil }),
                           accessibilityLabel: "Photos")
            }
            Spacer(minLength: 0)
            if context.canEditRoom && room.photoCount < Room.maxPhotos {
                AddPhotoMenu(title: "Another angle") { image in
                    let index = room.photoCount
                    guard let jpeg = image.jpegForUpload(), sync.savePhoto(jpeg, index: index, of: room) else { return }
                    photoIndex = index
                    stage = .photo
                    sync.activity = ActivityEvent(text: "Tap anything the first photo missed to add it", symbol: "plus", status: nil)
                }
            }
            IconButton(symbol: "plus.magnifyingglass", label: "Zoom in on the photo", filled: true) { showZoom = true }
                .disabled(photos.isEmpty)
        }
    }

    @ViewBuilder private func stageView(numbers: [UUID: Int]) -> some View {
        Group {
            if stage == .model {
                RoomModelView(room: room, entries: DesignResolver.resolve(items: items, design: nil, room: room).entries,
                              selectedId: selectedId) { id in selectedId = id }
                    .aspectRatio(4 / 3, contentMode: .fit)
            } else if let image = RoomPhotos.image(roomId: room.id, index: photos.contains(photoIndex) ? photoIndex : (photos.first ?? 0),
                                                   revision: sync.photoRevision) {
                let shownPhoto = photos.contains(photoIndex) ? photoIndex : (photos.first ?? 0)
                PhotoWithPins(
                    image: image,
                    pins: items.compactMap { item in
                        item.pin(on: shownPhoto).map {
                            PhotoPin(id: item.id, number: numbers[item.id] ?? 0, label: item.name, point: $0,
                                     status: item.status, statusText: SortRules.spokenStatus(item, room: room),
                                     isSelected: item.id == selectedId)
                        }
                    },
                    onTapPin: { id in selectedId = selectedId == id ? nil : id },
                    photoHint: context.canEditRoom ? "Double-tap to add something" : "",
                    onTapPhoto: selecting ? nil : { point in
                        if context.canEditRoom {
                            session.addItem = AddItemRequest(pin: point, photo: shownPhoto)
                        } else {
                            // Only the host adds things; say so rather than doing nothing.
                            sync.activity = ActivityEvent(text: "Only \(room.name(of: .host)) can add objects to this room",
                                                          symbol: "info.circle", status: nil)
                        }
                    },
                    onMovePin: context.canEditRoom ? { id, point in
                        if let item = items.first(where: { $0.id == id }) {
                            SortActions.setPin(point, photo: shownPhoto, for: item, sync: sync)
                        }
                    } : nil)
            } else {
                noPhoto
            }
        }
        .frame(maxWidth: .infinity)
        .background(Color.stage)
        .clipShape(RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
    }

    @ViewBuilder private var noPhoto: some View {
        VStack(spacing: Space.m) {
            Image(systemName: "photo").font(.glyph(.large)).foregroundStyle(Color.textSecondary).accessibilityHidden(true)
            Text(context.canEditRoom ? "Add a photo of the room to number the objects in it." : "No photo yet")
                .textRole(.secondary).multilineTextAlignment(.center)
            if context.canEditRoom {
                AddPhotoMenu(title: "Add a photo") { image in
                    if let jpeg = image.jpegForUpload() { sync.savePhoto(jpeg, index: 0, of: room); photoIndex = 0 }
                }
                .buttonStyle(.app(.neutral, size: .compact, width: .hug))
            }
        }
        .padding(Space.xxl)
        .frame(maxWidth: .infinity, minHeight: Size.previewImageMax)
    }

    /// Nothing added yet: one way in. The sheet offers a photo (camera or library), a scan where
    /// the phone can, or adding by hand. Guests just see that nothing is here.
    private var emptyState: some View {
        ScrollView {
            VStack(spacing: Space.xl) {
                if context.canEditRoom {
                    Button { showAddItems = true } label: {
                        let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        VStack(spacing: Space.s) {
                            Image(systemName: "plus").font(.screenTitle)
                            Text("Add items").font(.bodyStrong)
                        }
                        .foregroundStyle(Color.iconNeutral)
                        .frame(maxWidth: .infinity, minHeight: Size.row * 4)
                        .overlay(shape.strokeBorder(Color.outline, style: StrokeStyle(lineWidth: Stroke.regular, dash: Stroke.dashed)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                } else {
                    NoItemsYetView(context: context, message: "") {}
                }
            }
            .padding(Space.page)
        }
        .addSheet("Add items", isPresented: $showAddItems, extras: addItemRows) { image in
            if let jpeg = image.jpegForUpload() { sync.savePhoto(jpeg, index: 0, of: room) }
        }
    }

    private var addItemRows: [AddSheetRow] {
        var rows: [AddSheetRow] = []
        if DeviceCapabilities.canScanRooms {
            rows.append(AddSheetRow(title: "Scan the room", symbol: "viewfinder") { consent { session.showScan = true } })
        }
        rows.append(AddSheetRow(title: "Add by hand", symbol: "square.and.pencil") { session.addItem = AddItemRequest() })
        return rows
    }
}

/// Owner and decision filters for the list.
struct ItemFilter: Equatable {
    enum OwnerFilter: Hashable { case any, mine, theirs, both }
    var owner: OwnerFilter = .any
    var decision: ItemStatus?

    var isActive: Bool { owner != .any || decision != nil }

    func passes(_ item: Item, me: Role) -> Bool {
        let ownerOK: Bool = switch owner {
        case .any: true
        case .mine: item.owner == Owner(me)
        case .theirs: item.owner == Owner(me.other)
        case .both: item.owner == .shared
        }
        return ownerOK && (decision == nil || item.status == decision)
    }
}

struct FilterSheet: View {
    let room: Room
    let me: Role
    @Binding var filter: ItemFilter
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel("Owner")
                        PickRow(title: "Anyone", isSelected: filter.owner == .any) { filter.owner = .any }
                        PickRow(title: "Me", isSelected: filter.owner == .mine) { filter.owner = .mine }
                        if room.hasGuest {
                            PickRow(title: room.name(of: me.other), isSelected: filter.owner == .theirs) { filter.owner = .theirs }
                            PickRow(title: "Both", isSelected: filter.owner == .both) { filter.owner = .both }
                        }
                    }
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel("Decision")
                        PickRow(title: "Any decision", isSelected: filter.decision == nil) { filter.decision = nil }
                        ForEach(ItemStatus.decisions, id: \.self) { status in
                            PickRow(title: status.shortLabel, isSelected: filter.decision == status) { filter.decision = status }
                        }
                    }
                    Button("Show items") { dismiss() }.buttonStyle(.app)
                    Button("Clear filters") { filter = ItemFilter() }.buttonStyle(.app(.neutral, size: .compact))
                        .frame(maxWidth: .infinity)
                }
                .padding(Space.page)
            }
            .appSheet()
            .appNavigation("Filter items")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// "Another angle": take a photo or pick one, as a menu.
struct AddPhotoMenu: View {
    let title: String
    var onPick: (UIImage) -> Void
    @Environment(\.captureConsent) private var consent
    @State private var showCamera = false
    @State private var showLibrary = false

    var body: some View {
        Menu {
            if CameraPicker.isAvailable {
                Button("Take a photo", systemImage: "camera") { consent { showCamera = true } }
            }
            Button("Choose from library", systemImage: "photo.on.rectangle") { consent { showLibrary = true } }
        } label: {
            Label(title, systemImage: "camera")
        }
        .menuStyle(.button)
        .buttonStyle(.app(.primary, size: .compact))
        .photoLibraryImport(isPresented: $showLibrary, onPick: onPick)
        .fullScreenCover(isPresented: $showCamera) { CameraCapture(onPick: onPick) }
    }
}

/// The photo, large, with pinch to zoom.
struct PhotoZoomView: View {
    let room: Room
    let photo: Int
    let items: [Item]
    @Environment(\.dismiss) private var dismiss
    @Environment(SyncEngine.self) private var sync
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView([.horizontal, .vertical]) {
                    if let image = RoomPhotos.image(roomId: room.id, index: photo, revision: sync.photoRevision) {
                        let numbers = Dictionary(uniqueKeysWithValues: items.filter(\.hasPin).enumerated().map { ($1.id, $0 + 1) })
                        PhotoWithPins(image: image, pins: items.compactMap { item in
                            item.pin(on: photo).map {
                                PhotoPin(id: item.id, number: numbers[item.id] ?? 0, label: item.name, point: $0,
                                         status: item.status, statusText: SortRules.spokenStatus(item, room: room))
                            }
                        })
                        .frame(width: geo.size.width * scale * pinch)
                    }
                }
            }
            .gesture(MagnifyGesture().updating($pinch) { value, state, _ in state = value.magnification }
                .onEnded { value in scale = min(max(scale * value.magnification, 1), 4) })
            .background(Color.stage)
            .appNavigation("Photo")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button { scale = max(1, scale / 1.5) } label: { Image(systemName: "minus.magnifyingglass") }
                        .accessibilityLabel("Zoom out")
                    Spacer()
                    Button { scale = min(4, scale * 1.5) } label: { Image(systemName: "plus.magnifyingglass") }
                        .accessibilityLabel("Zoom in")
                }
            }
        }
    }
}

/// Where the list's rows are on screen, and the List's own scroll view. Not observed, so it
/// updates on every scroll frame without redrawing anything.
@MainActor
private final class RowFrames {
    var rows: [UUID: CGRect] = [:]
    var viewport: CGRect = .zero
    weak var scrollView: UIScrollView?
    /// A tiny UIKit view inside each row, to read where UIKit really has it (SwiftUI's reported
    /// positions lag behind while the list is updating).
    private var markers: [UUID: WeakView] = [:]
    private var held: (id: UUID, screenY: CGFloat, until: CFTimeInterval)?
    private var link: CADisplayLink?

    func isVisible(_ id: UUID) -> Bool {
        guard let frame = rows[id], frame.height > 0 else { return false }
        return frame.intersects(viewport)
    }

    func mark(_ id: UUID, _ view: UIView) { markers[id] = WeakView(view) }

    /// The row's top in the scroll view's content.
    private func contentY(_ id: UUID) -> CGFloat? {
        guard let scroll = scrollView, let view = markers[id]?.view, view.window != nil, view.isDescendant(of: scroll)
        else { return nil }
        return view.convert(CGPoint.zero, to: scroll).y
    }

    /// Keeps a row at the same height on screen while the list changes around it: for a moment,
    /// every frame, the list scrolls by however far the row has moved. Stops if the person scrolls.
    func hold(_ id: UUID) {
        guard let scroll = scrollView, let y = contentY(id) else { return }
        held = (id, y - scroll.contentOffset.y, CACurrentMediaTime() + 0.6)
        guard link == nil else { return }
        let link = CADisplayLink(target: LinkTarget { [weak self] in self?.tick() }, selector: #selector(LinkTarget.fire))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func tick() {
        guard let held, let scroll = scrollView, CACurrentMediaTime() < held.until,
              !scroll.isTracking, !scroll.isDecelerating else {
            link?.invalidate(); link = nil; self.held = nil
            return
        }
        guard let y = contentY(held.id) else { return }
        let top = -scroll.adjustedContentInset.top
        let bottom = max(top, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
        let target = min(max(y - held.screenY, top), bottom)
        if abs(scroll.contentOffset.y - target) > 0.5 { scroll.contentOffset.y = target }
    }
}

private struct WeakView {
    weak var view: UIView?
    init(_ view: UIView) { self.view = view }
}

/// CADisplayLink holds its target strongly; this keeps RowFrames out of that cycle.
private final class LinkTarget: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func fire() { action() }
}

/// Registers a row's UIKit position marker.
private struct RowMarker: UIViewRepresentable {
    let id: UUID
    let frames: RowFrames

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { frames.mark(id, view) }
}

/// Finds the UIScrollView a SwiftUI List is drawn in.
private struct ScrollViewFinder: UIViewRepresentable {
    let found: (UIScrollView) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        DispatchQueue.main.async { [weak view] in
            var next = view?.superview
            while let candidate = next, !(candidate is UIScrollView) { next = candidate.superview }
            if let scroll = next as? UIScrollView { found(scroll) }
        }
    }
}

// MARK: - Sort tab (reworked)

/// Sort tab. Swipe between the room's photos; under each one are that photo's objects, split by
/// whose turn it is. Tapping an object opens one sheet for its decision, owner and asking.
/// "Select several" gives a few objects the same decision at once.
struct SortView: View {
    let room: Room
    @Environment(SyncEngine.self) private var sync
    @Environment(RoomSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.captureConsent) private var consent
    @Query private var items: [Item]

    /// What the swipe is showing: one of the room's photos, the objects that aren't on any
    /// photo (scanned, or added without a pin), or the "Add a photo" tile at the end.
    enum Page: Hashable { case model, photo(Int), other, add }
    enum Turn: Hashable { case mine, theirs, decided }

    @State private var page: Page = .photo(0)
    /// The picture shows the room in 3D instead of its photos.
    @State private var show3D = false
    @State private var fullScreen3D = false
    @State private var turn: Turn = .mine
    @State private var opened: Opened?
    @State private var selecting = false
    @State private var selectedIds: Set<UUID> = []
    @State private var showAdd = false
    @State private var showPhotoSources = false
    @State private var showAddItems = false
    @State private var findIn: PhotoToSearch?
    /// A pin being added by hand, while it's dragged onto the object.
    @State private var placing: CGPoint?
    @State private var placingId = UUID()
    @State private var naming: NewPin?
    @State private var showSummary = false
    /// "Add a photo of Table": the object, while its photo is chosen and cropped.
    @State private var photoFor: Item?
    @State private var showItemPhoto = false

    /// The list an object was opened from, so "Save and next" walks the same list.
    struct Opened: Identifiable {
        let id = UUID()
        let queue: [Item]
        let start: Int
    }

    private struct PhotoToSearch: Identifiable {
        let id = UUID()
        let index: Int
        let image: UIImage
    }

    private struct NewPin: Identifiable {
        let id = UUID()
        let point: CGPoint
        let photo: Int
        let picture: UIImage?
    }

    init(room: Room) {
        self.room = room
        _items = Query(Item.live(in: room.id))
    }

    private var context: RoomContext { session.context(room, userId: sync.userId) }
    private var me: Role { context.me }
    private var photos: [Int] { RoomPhotos.available(room, revision: sync.photoRevision) }
    /// Things this person answers for (the progress line counts these).
    private var relevant: [Item] { me == .guest ? SortRules.items(Array(items), belongingTo: .guest) : Array(items) }
    private var openCount: Int { relevant.filter { !$0.isDecided }.count }
    /// One number per object, the same on its pin and its row.
    private var numbers: [UUID: Int] {
        Dictionary(uniqueKeysWithValues: items.enumerated().map { ($1.id, $0 + 1) })
    }

    private func isOnAPhoto(_ item: Item) -> Bool { item.hasPin && photos.contains(item.pinPhoto) }

    private var pages: [Page] {
        var all: [Page] = photos.map { Page.photo($0) }
        // Objects that aren't on any photo (scanned furniture) have no page of their own: they're
        // in the 3D room, which lists every object.
        if context.canEditRoom && room.photoCount < Room.maxPhotos { all.append(.add) }
        return all
    }

    /// What the picture shows: the 3D room while the switch is on 3D, otherwise the swipe's page.
    private var current: Page {
        if (show3D || only3D) && !items.isEmpty { return .model }
        return pages.contains(page) ? page : (pages.first ?? .other)
    }
    /// A room with objects but no photos of it (a scanned room): there is nothing to swipe, so
    /// the picture is the 3D room and the Photos/3D switch isn't offered.
    private var only3D: Bool { photos.isEmpty && !items.isEmpty }
    private var swipePage: Page { pages.contains(page) ? page : (pages.first ?? .other) }

    private func objects(on page: Page) -> [Item] {
        switch page {
        case .model: Array(items)
        case .photo(let i): items.filter { $0.hasPin && $0.pinPhoto == i }
        case .other: items.filter { !isOnAPhoto($0) }
        case .add: []
        }
    }

    private func turn(of item: Item) -> Turn {
        if item.isDecided { return .decided }
        return SortRules.rank(item, me: me, in: room) <= 1 ? .mine : .theirs
    }

    private var shown: [Item] { objects(on: current).filter { turn(of: $0) == turn } }

    var body: some View {
        Group {
            if items.isEmpty && photos.isEmpty {
                emptyState
            } else {
                content
            }
        }
        .pageBackground()
        .roomChrome(room)
        .sheet(item: $opened) { open in
            SortObjectSheet(room: room, queue: open.queue, start: open.start, numbers: numbers)
        }
        .sheet(isPresented: $showAdd) { addSheet }
        .sheet(item: $naming) { pin in
            NamePinSheet(picture: pin.picture) { name in addPinned(name, at: pin) }
        }
        .sheet(item: $findIn) { target in
            DetectionReviewSheet(image: target.image, existing: existingThings(on: target.index),
                                 ownerChoices: ownerChoices, defaultOwner: SortActions.defaultOwner(in: room, items: Array(items))) { chosen, owner in
                addSuggestions(chosen, photo: target.index, owner: owner)
            }
        }
        .sheet(isPresented: $showSummary) {
            SortSummarySheet(items: relevant, room: room, me: me) { router.roomTab = room.planEnabled ? .plan : .room }
        }
        .photoSourcePicker(isPresented: $showPhotoSources, cameraAlternative: addByHand) { image in addPhoto(image) }
        .itemPhotoPicker(isPresented: $showItemPhoto) { image in
            if let item = photoFor { sync.setPhoto(image, for: item) }
            photoFor = nil
        }
        .onChange(of: openCount) { old, new in
            if old > 0 && new == 0 && !relevant.isEmpty { showSummary = true }
        }
        .onAppear {
            openRequestedTurn()
        }
        .fullScreenCover(isPresented: $fullScreen3D) {
            SortRoomFullScreen(room: room, items: Array(items), numbers: numbers)
        }
    }

    /// The People tab's "Waiting" rows open Sort on the pill they're about, and on a photo that
    /// has such an object.
    private func openRequestedTurn() {
        guard let wanted = session.openSortTurn else { return }
        session.openSortTurn = nil
        turn = wanted
        if let first = pages.first(where: { p in objects(on: p).contains { turn(of: $0) == wanted } }) { page = first }
    }

    // MARK: Page

    private var content: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    progress
                    carousel
                    if current != .model {
                        dotsRow
                    } else if only3D && context.canEditRoom {
                        HStack {
                            Spacer()
                            Button { consent { showPhotoSources = true } } label: { Label("Add a photo", systemImage: "plus") }
                                .font(.buttonCompact)
                                .foregroundStyle(Color.accent)
                                .frame(minHeight: Size.tapTarget)
                                .buttonStyle(.plain)
                        }
                    }
                    if current != .add {
                        turnPills
                        listHeader.id("list")
                        list
                    }
                }
                .pagePadding()
            }
            .safeAreaInset(edge: .bottom) { bottomBar }
            // Selecting brings the list to the top, so the decisions bar doesn't cover its rows.
            .onChange(of: selecting) { _, on in
                if on { withAnimation { proxy.scrollTo("list", anchor: .top) } }
            }
            .onChange(of: selectedIds.isEmpty) { _, empty in
                guard selecting, !empty else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    withAnimation { proxy.scrollTo("list", anchor: .top) }
                }
            }
        }
    }

    private var progress: some View {
        let done = relevant.filter(\.isDecided).count
        return VStack(alignment: .leading, spacing: Space.s) {
            Text("\(done) of \(relevant.count) sorted").textRole(.bodyStrong)
            ProgressBar(value: relevant.isEmpty ? 0 : Double(done) / Double(relevant.count))
        }
    }

    // MARK: Photos

    private var carousel: some View {
        Group {
            if current == .model {
                // More height than a photo, so the room is easy to see.
                slide(.model)
                    .frame(height: Size.cardImageMax * 1.5)
                    .overlay(alignment: .bottomTrailing) {
                        IconButton(symbol: "arrow.up.left.and.arrow.down.right", label: "Full screen", filled: true) {
                            fullScreen3D = true
                        }
                        .padding(Space.s)
                    }
            } else {
                TabView(selection: Binding(get: { swipePage }, set: { new in
                    page = new
                    selecting = false
                    selectedIds = []
                    placing = nil
                })) {
                    ForEach(pages, id: \.self) { p in
                        slide(p).tag(p)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                // Same height as the 3D room, so the page doesn't jump when switching.
                .frame(height: Size.cardImageMax * 1.5)
            }
        }
        .overlay(alignment: .topTrailing) {
            if !items.isEmpty && placing == nil && !only3D { viewSwitch.padding(Space.s) }
        }
    }

    /// "Photos | 3D" on the picture it changes. The selected side is solid sage.
    private var viewSwitch: some View {
        HStack(spacing: 0) {
            switchSide("Photos", isOn: !show3D) { show3D = false }
            switchSide("3D", isOn: show3D) { show3D = true }
        }
        .padding(Space.xs / 2)
        .background(Color.surface, in: Capsule())
        .elevation(.card)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show")
    }

    private func switchSide(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation {
                action()
                selecting = false
                selectedIds = []
            }
        } label: {
            Text(title)
                .font(.detailStrong)
                .foregroundStyle(isOn ? Color.onAccent : Color.textPrimary)
                .padding(.horizontal, Space.m)
                .frame(minHeight: Size.tapTarget - Space.s)
                .background(isOn ? Color.accent : Color.clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }

    @ViewBuilder private func slide(_ p: Page) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous)
        switch p {
        case .model:
            // The same 3D room as the Redesign tab. Tapping a piece opens it, like tapping a pin.
            RoomModelView(room: room, entries: DesignResolver.resolve(items: Array(items), design: nil, room: room).entries,
                          showsLeavingLabels: false, selectedId: nil) { id in if let id { tapPin(id) } }
                .background(Color.stage)
                .clipShape(shape)
        case .photo(let i):
            if let image = RoomPhotos.image(roomId: room.id, index: i, revision: sync.photoRevision) {
                PhotoWithPins(image: image, pins: pins(on: i),
                              onTapPin: { id in tapPin(id) },
                              onTapPhoto: context.canEditRoom ? { point in placing = point } : nil,
                              onMovePin: { id, point in movePin(id, to: point, photo: i) },
                              fill: true)
                    .clipShape(shape)
            } else {
                shape.fill(Color.surfaceMuted)
            }
        case .other:
            VStack(spacing: Space.s) {
                Image(systemName: "square.dashed").font(.screenTitle).accessibilityHidden(true)
                Text("Not in a photo").font(.bodyStrong)
            }
            .foregroundStyle(Color.iconNeutral)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(shape.fill(Color.surface))
        case .add:
            Button { consent { showPhotoSources = true } } label: {
                VStack(spacing: Space.s) {
                    Image(systemName: "plus").font(.screenTitle)
                    Text("Add a photo").font(.bodyStrong)
                }
                .foregroundStyle(Color.iconNeutral)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(shape.strokeBorder(Color.outline, style: StrokeStyle(lineWidth: Stroke.regular, dash: Stroke.dashed)))
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
        }
    }

    private func pins(on photo: Int) -> [PhotoPin] {
        var all: [PhotoPin] = items.compactMap { item in
            guard item.pinPhoto == photo, let point = item.pin(on: photo) else { return nil }
            return PhotoPin(id: item.id, number: numbers[item.id] ?? 0, label: item.name, point: point,
                            mark: item.isDecided ? .confirmed : nil)
        }
        if let placing, current == .photo(photo) {
            all.append(PhotoPin(id: placingId, number: items.count + 1, label: "Drag onto the object", point: placing,
                                isSelected: true, spokenLabel: "New pin. Drag it onto the object.", highlight: .attention))
        }
        return all
    }

    private func tapPin(_ id: UUID) {
        guard id != placingId, let item = items.first(where: { $0.id == id }) else { return }
        if selecting {
            toggleSelected(item)
        } else {
            let queue = objects(on: current)
            opened = Opened(queue: queue, start: queue.firstIndex { $0.id == id } ?? 0)
        }
    }

    private func movePin(_ id: UUID, to point: CGPoint, photo: Int) {
        if id == placingId {
            placing = point
        } else if context.canEditRoom, let item = items.first(where: { $0.id == id }) {
            SortActions.setPin(point, photo: photo, for: item, sync: sync)
        }
    }

    /// Which photo, as dots; and the one way to add, beside the photo it adds to.
    private var dotsRow: some View {
        ZStack {
            HStack(spacing: 0) {
                ForEach(pages, id: \.self) { p in
                    // Tapping a dot goes to its page (the 3D room turns under a finger, so it
                    // can't be swiped away from). The room's dot is a square.
                    Button {
                        withAnimation { page = p }
                        selecting = false
                        selectedIds = []
                        placing = nil
                    } label: {
                        RoundedRectangle(cornerRadius: p == .model ? 2 : 4, style: .continuous)
                            .fill(p == current ? Color.accent : Color.trackOnMuted)
                            .frame(width: p == current ? 18 : (p == .model ? 8 : 7), height: p == .model ? 8 : 7)
                            .frame(minWidth: 22, minHeight: Size.tapTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(dotLabel(p))
                    .accessibilityAddTraits(p == current ? [.isSelected] : [])
                }
            }
            if context.canEditRoom && current != .add {
                HStack {
                    Spacer()
                    Button { showAdd = true } label: { Label("Add", systemImage: "plus") }
                        .font(.buttonCompact)
                        .foregroundStyle(Color.accent)
                        .frame(minHeight: Size.tapTarget)
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add to this room")
                }
            }
        }
        .frame(minHeight: Size.tapTarget)
    }

    private func dotLabel(_ p: Page) -> String {
        switch p {
        case .model: "3D room"
        case .photo(let i): "Photo \((photos.firstIndex(of: i) ?? 0) + 1)"
        case .other: "Not in a photo"
        case .add: "Add a photo"
        }
    }

    // MARK: Whose turn

    private var theirsTitle: String {
        me == .host && !room.hasGuest ? "Someone else" : room.name(of: me.other)
    }

    private var turnPills: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel("Waiting on")
            HStack(spacing: Space.s) {
                pill(.mine, "You")
                pill(.theirs, theirsTitle)
                pill(.decided, "Decided", symbol: "checkmark")
            }
        }
    }

    /// Three equal pills on one line, each with how many of this photo's objects it holds.
    private func pill(_ t: Turn, _ title: String, symbol: String? = nil) -> some View {
        let count = objects(on: current).filter { turn(of: $0) == t }.count
        return Button {
            turn = t
            selecting = false
            selectedIds = []
        } label: {
            HStack(spacing: Space.xs) {
                if let symbol { Image(systemName: symbol).font(.badge).accessibilityHidden(true) }
                Text(title).lineLimit(1).minimumScaleFactor(0.75)
                if count > 0 { Text("\(count)").opacity(0.75) }
            }
            .padding(.horizontal, -Space.s)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(AppChipStyle(isSelected: turn == t))
        .accessibilityLabel(count > 0 ? "\(title), \(count)" : title)
        .accessibilityAddTraits(turn == t ? [.isSelected] : [])
    }

    // MARK: List

    private var listTitle: String {
        let n = shown.count
        let objects = "\(n) \(n == 1 ? "object" : "objects")"
        if case .photo(let i) = current, photos.count > 1 {
            return "\(objects) in photo \((photos.firstIndex(of: i) ?? 0) + 1)"
        }
        if current == .model { return "\(objects) in the room" }
        return current == .other && !photos.isEmpty ? "\(objects) not in a photo" : objects.prefix(1).uppercased() + objects.dropFirst()
    }

    private var listHeader: some View {
        HStack(spacing: Space.m) {
            Text(listTitle).textRole(.label).accessibilityAddTraits(.isHeader)
            Spacer()
            if !shown.isEmpty && !context.readOnly {
                Button(selecting ? "Cancel" : "Select several") {
                    selecting.toggle()
                    selectedIds = []
                }
                .font(.buttonCompact)
                .foregroundStyle(Color.accent)
                .frame(minHeight: Size.tapTarget)
                .buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private var list: some View {
        if shown.isEmpty {
            Text(emptyText)
                .textRole(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(Space.xl)
                .card(padding: 0)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, item in
                    if i > 0 { Hairline(inset: Space.l) }
                    row(item)
                }
            }
            .card(padding: 0)
        }
    }

    private var emptyText: String {
        switch turn {
        case .mine: "Nothing here for you to decide."
        case .theirs: me == .host && !room.hasGuest ? "Nothing here is waiting to be shared." : "Nothing here is waiting for \(room.name(of: me.other))."
        case .decided: "Nothing here is decided yet."
        }
    }

    /// Number · picture · name, with its decision as a tag. The number becomes a tick once decided.
    private func row(_ item: Item) -> some View {
        Button { tapRow(item) } label: {
            HStack(spacing: Space.m) {
                if selecting {
                    TickBadge(isOn: selectedIds.contains(item.id))
                } else if item.isDecided {
                    TickBadge(isOn: true)
                } else {
                    NumberBadge(number: numbers[item.id] ?? 0, size: Size.tick)
                }
                ItemThumb(item: item)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(item.name).textRole(.bodyStrong).multilineTextAlignment(.leading)
                    // The status tag comes first and never shrinks; the owner tag goes beside it
                    // when there's room, otherwise on the line under it.
                    FlowLayout(spacing: Space.xs) {
                        if item.isDecided {
                            StatusTag(item: item, room: room, me: me)
                        } else if item.askBy == me {
                            Text("Asked \(room.name(of: me.other))").textRole(.secondary)
                        } else if SortRules.isAskedOf(item, me: me), let by = item.askBy {
                            Text("\(room.name(of: by)) asked you").textRole(.secondary)
                        }
                        if let owner = SortRules.ownerLabel(item, room: room, me: me) {
                            AppTag(kind: .neutral, text: owner)
                        }
                    }
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                if !selecting { RowChevron() }
            }
            .padding(.horizontal, Space.l)
            .padding(.vertical, Space.l)
            .frame(minHeight: Size.row + Space.xl)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(SortRules.accessibilityName(item, room: room))
        .accessibilityAddTraits(selecting && selectedIds.contains(item.id) ? [.isSelected] : [])
        .contextMenu {
            if !selecting && SortActions.canRemove(item, context: context) {
                Button("Delete", systemImage: "trash", role: .destructive) { delete(item) }
            }
        }
        .accessibilityActions {
            if !selecting && SortActions.canRemove(item, context: context) {
                Button("Delete") { delete(item) }
            }
        }
        // "Add photo" on the thumbnail of an object shown with its icon. Outside the row's button,
        // so it can be tapped on its own.
        .overlay(alignment: .leading) {
            if !selecting, canAddPhoto(item), !item.hasPin {
                Color.clear
                    .frame(width: Size.thumbnail, height: Size.thumbnail)
                    .addPhotoBadge(true, name: item.name) { photoFor = item; showItemPhoto = true }
                    .padding(.leading, Space.l + Size.tick + Space.m)
            }
        }
        // Tapping the tick of a decided object clears its decision, so it goes back to be decided.
        .overlay(alignment: .leading) {
            if !selecting, item.isDecided, !context.readOnly, SortRules.canDecide(item, as: me, in: room) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation { SortActions.choose(item.status, for: item, as: me, in: room, sync: sync) }
                } label: {
                    Color.clear
                        .frame(width: Space.l + Size.tick + Space.s)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear decision for \(item.name)")
            }
        }
    }

    /// No photo of its own yet, and this person may add one (not while previewing a joined guest).
    private func canAddPhoto(_ item: Item) -> Bool {
        !context.readOnly && !ItemPhotos.hasOwnPhoto(item) && !sync.isLoadingPhoto(of: item)
    }

    private func delete(_ item: Item) {
        selectedIds.remove(item.id)
        withAnimation { SortActions.remove(item, sync: sync) }
    }

    private func tapRow(_ item: Item) {
        if selecting {
            toggleSelected(item)
        } else {
            let queue = shown
            opened = Opened(queue: queue, start: queue.firstIndex { $0.id == item.id } ?? 0)
        }
    }

    private func toggleSelected(_ item: Item) {
        if selectedIds.contains(item.id) { selectedIds.remove(item.id) } else { selectedIds.insert(item.id) }
    }

    // MARK: Bottom bar

    @ViewBuilder private var bottomBar: some View {
        if let placing {
            VStack(spacing: Space.m) {
                Button("Cancel pin") { self.placing = nil }
                    .buttonStyle(.app(.neutral))
                Button("Name this object") { nameThePin(at: placing) }
                    .buttonStyle(.app(.primary))
            }
            .padding(.horizontal, Space.page)
            .padding(.vertical, Space.m)
            .barBackground()
        } else if selecting && !selectedIds.isEmpty {
            bulkBar
        }
    }

    /// "2 selected. What happens to them?" and the five decisions.
    private var bulkBar: some View {
        let n = selectedIds.count
        return VStack(alignment: .leading, spacing: Space.m) {
            Text("\(n) selected. What happens to \(n == 1 ? "it" : "them")?").textRole(.bodyStrong)
            HStack(alignment: .top, spacing: 0) {
                ForEach(ItemStatus.decisions, id: \.self) { status in
                    Button { applyToSelected(status) } label: {
                        VStack(spacing: Space.xs) {
                            Image(systemName: status.icon)
                                .font(.button)
                                .foregroundStyle(status.tone.icon)
                                .frame(width: Size.tapTarget, height: Size.tapTarget)
                                .background(status.tone.tint, in: Circle())
                                .accessibilityHidden(true)
                            Text(status.shortLabel)
                                .font(.badge)
                                .foregroundStyle(Color.textPrimary)
                                .lineLimit(2)
                                .minimumScaleFactor(0.75)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .card(padding: Space.l)
        .padding(.horizontal, Space.m)
        .padding(.bottom, Space.s)
    }

    /// Gives every selected object this decision (or suggests it, for someone else's objects).
    private func applyToSelected(_ status: ItemStatus) {
        for item in items where selectedIds.contains(item.id) {
            if SortRules.canDecide(item, as: me, in: room) {
                if item.status != status { SortActions.choose(status, for: item, as: me, in: room, sync: sync) }
            } else if status != .unsure, !(item.suggestion == status && item.suggestedBy == me) {
                SortActions.choose(status, for: item, as: me, in: room, sync: sync)
            }
        }
        selecting = false
        selectedIds = []
    }

    // MARK: Adding

    /// One "Add", beside the photo: an object on this photo (a pin), or another photo of the room.
    private var addSheet: some View {
        let onPhoto: Bool = { if case .photo = current { return true } else { return false } }()
        let canAddPhoto = room.photoCount < Room.maxPhotos
        return VStack(alignment: .leading, spacing: Space.l) {
            Text("Add to this room").textRole(.screenTitle).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                if onPhoto {
                    addRow("An object in this photo", detail: "Drop a pin on it and name it", symbol: "mappin.and.ellipse") {
                        showAdd = false
                        placing = CGPoint(x: 0.5, y: 0.5)
                    }
                }
                if onPhoto && canAddPhoto { Hairline(inset: Size.iconCircle + Space.m) }
                if canAddPhoto {
                    addRow("Another photo of the room", detail: "The app finds the objects in it", symbol: "photo.on.rectangle") {
                        showAdd = false
                        // After this sheet has closed.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { consent { showPhotoSources = true } }
                    }
                }
            }
        }
        .padding(Space.page)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fittedSheet()
    }

    private func addRow(_ title: String, detail: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.m) {
                IconCircle(symbol: symbol)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(title).textRole(.bodyStrong)
                    Text(detail).textRole(.secondary)
                }
                Spacer()
            }
            .padding(.vertical, Space.m)
            .frame(minHeight: Size.row + Space.l)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// A new room photo goes straight to its suggestions.
    private func addPhoto(_ image: UIImage) {
        let index = room.photoCount
        guard let jpeg = image.jpegForUpload(), sync.savePhoto(jpeg, index: index, of: room) else { return }
        page = .photo(index)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { findIn = PhotoToSearch(index: index, image: image) }
    }

    private func nameThePin(at point: CGPoint) {
        guard case .photo(let i) = current else { return }
        let box = CGRect(x: point.x - 0.1, y: point.y - 0.1, width: 0.2, height: 0.2)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
        let picture = RoomPhotos.image(roomId: room.id, index: i, revision: sync.photoRevision).flatMap { NewRoomFlow.crop($0, to: box) }
        naming = NewPin(point: point, photo: i, picture: picture)
    }

    private func addPinned(_ name: String, at pin: NewPin) {
        let all = Array(items)
        let item = SortActions.addItem(name: name, category: ItemCategory.guess(from: name),
                                       owner: SortActions.defaultOwner(in: room, items: all),
                                       pin: pin.point, photo: pin.photo, to: room, existing: all, sync: sync)
        if let picture = pin.picture {
            ItemPhotos.save(picture, for: item)
            sync.save(item)
        }
        placing = nil
        turn = turn(of: item)
    }

    /// "Whose are these?" when objects are added in bulk. Only once there's a second person.
    private var ownerChoices: [(owner: Owner, title: String)] {
        guard room.hasGuest else { return [] }
        return [(Owner(me), "Mine"), (Owner(me.other), SortRules.possessive(room.name(of: me.other))), (.shared, "Shared")]
    }

    private func existingThings(on photo: Int) -> [ExistingThing] {
        items.map {
            ExistingThing(id: $0.id, name: $0.name, category: $0.category, pin: $0.pin(on: photo),
                          scanned: $0.source == .scanned, pinnedAnywhere: $0.hasPin)
        }
    }

    /// Ticked suggestions: a scanned match gets its number on the photo; anything else is added.
    private func addSuggestions(_ chosen: [DetectionSuggestion], photo: Int, owner: Owner) {
        guard !chosen.isEmpty else { return }
        var all = Array(items)
        for s in chosen {
            if let match = s.match, let item = all.first(where: { $0.id == match.id }) {
                if item.name != s.name { item.name = s.name }
                SortActions.setPin(s.pin, photo: photo, for: item, sync: sync)
            } else {
                let item = SortActions.addItem(name: s.name, category: s.category, owner: owner, pin: s.pin, photo: photo,
                                               to: room, existing: all, sync: sync)
                if let source = RoomPhotos.image(roomId: room.id, index: photo, revision: sync.photoRevision),
                   let picture = NewRoomFlow.crop(source, to: s.box) {
                    ItemPhotos.save(picture, for: item)
                    sync.save(item)
                }
                all.append(item)
            }
        }
        page = .photo(photo)
    }

    // MARK: Nothing yet

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: Space.xl) {
                if context.canEditRoom {
                    Button { showAddItems = true } label: {
                        let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                        VStack(spacing: Space.s) {
                            Image(systemName: "plus").font(.screenTitle)
                            Text("Add items").font(.bodyStrong)
                        }
                        .foregroundStyle(Color.iconNeutral)
                        .frame(maxWidth: .infinity, minHeight: Size.row * 4)
                        .overlay(shape.strokeBorder(Color.outline, style: StrokeStyle(lineWidth: Stroke.regular, dash: Stroke.dashed)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                } else {
                    NoItemsYetView(context: context, message: "") {}
                }
            }
            .padding(Space.page)
        }
        .addSheet("Add items", isPresented: $showAddItems, extras: emptyRows, cameraAlternative: addByHand) { image in addPhoto(image) }
    }

    /// With the camera off, a room photo can't be taken: add the objects by hand instead.
    private var addByHand: AddSheetRow {
        AddSheetRow(title: "Add items by hand", symbol: "square.and.pencil") { session.addItem = AddItemRequest() }
    }

    private var emptyRows: [AddSheetRow] {
        var rows: [AddSheetRow] = []
        if DeviceCapabilities.canScanRooms {
            rows.append(AddSheetRow(title: "Scan the room", symbol: "viewfinder") { consent { session.showScan = true } })
        }
        rows.append(AddSheetRow(title: "Add by hand", symbol: "square.and.pencil") { session.addItem = AddItemRequest() })
        return rows
    }
}

/// One object: what happens to it, whose it is, and asking the other person. Opened from a list,
/// and "Save and next" moves through that same list without closing.
struct SortObjectSheet: View {
    let room: Room
    let queue: [Item]
    let start: Int
    let numbers: [UUID: Int]
    @Environment(\.dismiss) private var dismiss
    @Environment(SyncEngine.self) private var sync
    @Environment(RoomSession.self) private var session
    @State private var index: Int?
    @State private var name = ""
    @State private var renaming = false
    @State private var confirmRemove = false
    @State private var showAddGuest = false
    @State private var choosingPhoto = false
    @FocusState private var nameFocused: Bool

    private var position: Int { min(max(index ?? start, 0), queue.count - 1) }
    private var item: Item { queue[position] }
    private var context: RoomContext { session.context(room, userId: sync.userId) }
    private var me: Role { context.me }
    private var canDecide: Bool { SortRules.canDecide(item, as: me, in: room) }
    private var other: String { room.name(of: me.other) }
    /// The next object in the list that hasn't been removed.
    private var nextIndex: Int? {
        ((position + 1)..<queue.count).first { queue[$0].deletedAt == nil }
    }
    /// A decision (or, for someone else's object, my suggestion) is set.
    private var chosen: Bool {
        canDecide ? item.isDecided : (item.suggestion != nil && item.suggestedBy == me)
    }
    private var asked: Bool { item.askBy == me }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.xl + Space.m) {
                header
                notes
                VStack(alignment: .leading, spacing: Space.m) {
                    SectionLabel(canDecide ? "What happens to it?" : "Suggest what to do")
                    grid
                    if asked {
                        Text("\(other) sees this marked “Asked” and can decide it or reply.").textRole(.hint)
                    }
                }
                if room.hasGuest || me == .guest || context.canEditRoom { ownerPicker }
            }
            .padding(Space.page)
        }
        .scrollDismissesKeyboard(.interactively)
        // Removing and moving on sit at the bottom, away from the choices.
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: Space.l) {
                if SortActions.canRemove(item, context: context) {
                    Button(role: .destructive) { confirmRemove = true } label: {
                        HStack(spacing: Space.m) {
                            Image(systemName: "trash").accessibilityHidden(true)
                            Text("Remove object")
                        }
                        .font(.bodyText)
                        .foregroundStyle(Color.danger)
                        .frame(maxWidth: .infinity, minHeight: Size.tapTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Button(primaryTitle) { advance() }
                    .buttonStyle(.app(.primary))
            }
            .padding(.horizontal, Space.page)
            .padding(.top, Space.l)
            .padding(.bottom, Space.m)
            .background(Color.surface)
            .hidesWithKeyboard()
        }
        .disabled(context.readOnly)
        .appSheet()
        .presentationDetents([.fraction(0.82), .large])
        .presentationDragIndicator(.visible)
        .inviteFlow(isPresented: $showAddGuest, room: room, items: room.liveItems)
        .sheet(isPresented: $confirmRemove) {
            ConfirmSheet(title: "Remove \(item.name)?",
                         message: "Use this for objects that aren’t really here.",
                         confirmTitle: "Remove") {
                confirmRemove = false
                // Closes, so "Deleted Chair. Undo" can be seen.
                SortActions.remove(item, sync: sync)
                dismiss()
            } onCancel: { confirmRemove = false }
        }
    }

    // MARK: Sections

    private var header: some View {
        HStack(alignment: .center, spacing: Space.l) {
            ItemThumb(item: item, size: Size.thumbnailLarge)
                .addPhotoBadge(canAddPhoto, name: item.name) { choosingPhoto = true }
            VStack(alignment: .leading, spacing: Space.xs) {
                if renaming {
                    TextField("", text: $name)
                        .textFieldStyle(.app)
                        .submitLabel(.done)
                        .focused($nameFocused)
                        .onSubmit(commitName)
                        .accessibilityLabel("Object name")
                } else {
                    HStack(spacing: Space.s) {
                        Text(item.name).textRole(.sectionTitle)
                        if context.canEditRoom {
                            Button {
                                name = item.name
                                renaming = true
                                nameFocused = true
                            } label: {
                                Image(systemName: "pencil")
                                    .font(.buttonCompact)
                                    .foregroundStyle(Color.iconNeutral)
                                    .frame(width: Size.tapTarget, height: Size.tapTarget)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Rename")
                        }
                    }
                }
                Text("Object \(numbers[item.id] ?? position + 1)").textRole(.secondary)
                photoButtons
            }
            Spacer(minLength: 0)
        }
        .itemPhotoPicker(isPresented: $choosingPhoto) { image in sync.setPhoto(image, for: item) }
    }

    /// No photo of its own yet, and this person may add one.
    private var canAddPhoto: Bool { !context.readOnly && !ItemPhotos.hasOwnPhoto(item) && !sync.isLoadingPhoto(of: item) }

    /// "Add photo" for an object without one; "Change photo" and "Remove photo" for the host.
    @ViewBuilder private var photoButtons: some View {
        if canAddPhoto {
            Button { choosingPhoto = true } label: { Label("Add photo", systemImage: "camera") }
                .font(.buttonCompact)
                .foregroundStyle(Color.accent)
                .frame(minHeight: Size.tapTarget)
                .buttonStyle(.plain)
                .accessibilityLabel("Add a photo of \(item.name)")
        } else if context.canEditRoom && ItemPhotos.hasOwnPhoto(item) {
            HStack(spacing: Space.l) {
                Button("Change photo") { choosingPhoto = true }
                    .foregroundStyle(Color.accent)
                Button("Remove photo", role: .destructive) {
                    let target = item
                    Task { await sync.removePhoto(of: target) }
                }
                .foregroundStyle(Color.danger)
            }
            .font(.buttonCompact)
            .frame(minHeight: Size.tapTarget)
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder private var notes: some View {
        if let s = item.suggestion, let by = item.suggestedBy, by != me, !item.isDecided {
            NoteBar(text: "\(room.name(of: by)) suggests: \(s.shortLabel.lowercased())") {
                if canDecide {
                    Button("Use it") { SortActions.choose(s, for: item, as: me, in: room, sync: sync) }
                        .frame(minHeight: Size.tapTarget)
                }
            }
        }
        if SortRules.isAskedOf(item, me: me), let by = item.askBy {
            NoteBar(text: "\(room.name(of: by)) asked what you think should happen to this.")
        }
        if !canDecide, item.isDecided {
            Text("\(room.name(of: item.decidedBy ?? item.owner.role ?? .host)) chose \(SortRules.statusText(item, room: room, me: me).lowercased()).")
                .textRole(.secondary)
        }
    }

    /// The decisions as tiles, three to a row, with "Ask" as the last one.
    private var grid: some View {
        let showsAsk = room.hasGuest && !item.isDecided && !SortRules.isAskedOf(item, me: me)
        let columns = [GridItem(.flexible(), spacing: Space.s), GridItem(.flexible(), spacing: Space.s), GridItem(.flexible())]
        return LazyVGrid(columns: columns, spacing: Space.s) {
            ForEach(canDecide ? ItemStatus.decisions : ItemStatus.suggestions, id: \.self) { status in
                let on = canDecide ? item.status == status : (item.suggestion == status && item.suggestedBy == me)
                tile(tileLabel(status), symbol: status.icon, tone: status.tone, isOn: on) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    SortActions.choose(status, for: item, as: me, in: room, sync: sync)
                }
            }
            if showsAsk {
                askTile
            }
        }
    }

    private func tileLabel(_ status: ItemStatus) -> String {
        guard status == .sendToOwner else { return status.shortLabel }
        let to = item.owner.role ?? me
        return to == me ? "Send to me" : "Send to \(room.name(of: to))"
    }

    private func tile(_ title: String, symbol: String, tone: Tone, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: Space.s) {
                Image(systemName: symbol)
                    .font(.button)
                    .dynamicTypeSize(...Size.iconTypeLimit)
                    .foregroundStyle(isOn ? Color.onAccent : tone.icon)
                    .frame(width: Size.tapTarget, height: Size.tapTarget)
                    .background(isOn ? Color.onAccent.opacity(0.18) : tone.tint, in: Circle())
                    .accessibilityHidden(true)
                Text(title)
                    .font(.detailStrong)
                    .foregroundStyle(isOn ? Color.onAccent : Color.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, Space.xs)
            .frame(maxWidth: .infinity, minHeight: 104)
            .background(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous).fill(isOn ? Color.accent : Color.surfaceMuted))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }

    /// Asking is an alternative to deciding, so it sits in the grid, outlined instead of filled.
    private var askTile: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
        return Button {
            guard !asked else { return }
            SortActions.ask(about: item, as: me, sync: sync)
        } label: {
            VStack(spacing: Space.s) {
                Image(systemName: asked ? "checkmark.bubble" : "text.bubble")
                    .font(.button)
                    .dynamicTypeSize(...Size.iconTypeLimit)
                    .frame(width: Size.tapTarget, height: Size.tapTarget)
                    .accessibilityHidden(true)
                Text(asked ? "Asked \(other)" : "Ask \(other)")
                    .font(.detailStrong)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(asked ? Color.textSecondary : Color.textPrimary)
            .padding(.horizontal, Space.xs)
            .frame(maxWidth: .infinity, minHeight: 104)
            .background(shape.fill(Color.surface))
            .overlay(shape.strokeBorder(Color.outline, lineWidth: Stroke.regular))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }

    private var ownerPicker: some View {
        let named = room.hasGuest || me.other == .host
        let choices: [(Owner, String)] = [
            (Owner(me), "Mine"),
            (Owner(me.other), named ? SortRules.possessive(other) : SortRules.someoneElses),
            (.shared, "Shared"),
        ]
        let current: Owner = item.owner == .unassigned ? .host : item.owner
        return VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel("Belongs to")
            FlowLayout(spacing: Space.s) {
                ForEach(choices, id: \.0) { choice in
                    AppChip(title: choice.1, isSelected: current == choice.0) {
                        SortActions.setOwner(choice.0, for: item, sync: sync)
                    }
                }
            }
            if item.isDecided && item.owner != .shared {
                Text("Changing the owner clears the decision, so the new owner can decide.").textRole(.hint)
            }
            if SortRules.needsInvite(item, room: room) && context.canEditRoom {
                Button("Invite to decide") { showAddGuest = true }
                    .font(.detailStrong)
                    .foregroundStyle(Color.accent)
                    .frame(minHeight: Size.tapTarget)
                    .buttonStyle(.plain)
            }
        }
    }

    // MARK: Moving on

    /// The button says what it does: the choice is kept and the next object opens, or this closes.
    private var primaryTitle: String {
        let more = nextIndex != nil
        if chosen { return more ? "Save and next" : (canDecide ? "Save decision" : "Save suggestion") }
        if asked { return more ? "Next object" : "Done" }
        return more ? "Skip for now" : "Close"
    }

    private func advance() {
        commitName()
        if let next = nextIndex { index = next } else { dismiss() }
    }

    private func commitName() {
        defer { renaming = false }
        guard renaming, context.canEditRoom, !name.trimmed.isEmpty, name.trimmed != item.name else { return }
        item.name = name.trimmed
        sync.save(item)
    }
}

/// Names a pin added by hand: the part of the photo under it, a field, and Save.
private struct NamePinSheet: View {
    let picture: UIImage?
    var onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool

    private var trimmed: String { text.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            HStack(alignment: .bottom, spacing: Space.l) {
                if let picture {
                    Image(uiImage: picture).resizable().scaledToFill()
                        .frame(width: Size.thumbnailLarge + Space.m, height: Size.thumbnailLarge + Space.m)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: Space.s) {
                    SectionLabel("Object name")
                    TextField("", text: $text)
                        .textFieldStyle(.app)
                        .textInputAutocapitalization(.sentences)
                        .submitLabel(.done)
                        .focused($focused)
                        .onSubmit(save)
                        .accessibilityLabel("Object name")
                }
            }
            Button("Save", action: save)
                .buttonStyle(.app(.primary))
                .disabled(trimmed.isEmpty)
            Spacer(minLength: 0)
        }
        .padding(Space.page)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appSheet()
        // Tall enough that the keyboard doesn't cover Save.
        .presentationDetents([.fraction(0.75)])
        .onAppear { focused = true }
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        onSave(trimmed)
        dismiss()
    }
}

/// The Sort tab's 3D room over the whole screen. Tapping a piece opens its sheet; ✕ goes back.
private struct SortRoomFullScreen: View {
    let room: Room
    let items: [Item]
    let numbers: [UUID: Int]
    @Environment(\.dismiss) private var dismiss
    @State private var opened: SortView.Opened?

    var body: some View {
        RoomModelView(room: room, entries: DesignResolver.resolve(items: items, design: nil, room: room).entries,
                      showsLeavingLabels: false, selectedId: nil) { id in
            guard let id, let index = items.firstIndex(where: { $0.id == id }) else { return }
            opened = SortView.Opened(queue: items, start: index)
        }
        .ignoresSafeArea()
        .background(Color.stage.ignoresSafeArea())
        .overlay(alignment: .topLeading) {
            BackButton(label: "Close", symbol: "xmark") { dismiss() }
                .padding(.horizontal, Space.l)
                .padding(.top, Space.s)
        }
        .sheet(item: $opened) { open in
            SortObjectSheet(room: room, queue: open.queue, start: open.start, numbers: numbers)
        }
    }
}
