import SceneKit
import SwiftData
import SwiftUI

/// Room plan tab. Starts with the room as it is now (no sorting needed); things Sort sends out are
/// hidden. The host places furniture in "Proposed layout", saves versions and shares one; the guest
/// looks and reacts with "Looks good" or "One thing…".
struct RoomPlanView: View {
    let room: Room
    @Environment(SyncEngine.self) private var sync
    @Environment(RoomSession.self) private var session
    @Environment(Router.self) private var router
    @Environment(\.captureConsent) private var consent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query private var items: [Item]
    @Query private var designs: [Design]

    @State private var selectedPiece: UUID?
    @State private var search = ""
    /// Bumped to scroll back up to the room after placing something.
    @State private var scrollRequest = 0
    @State private var detailPiece: CatalogPiece?
    @State private var showCustom = false
    @State private var showPreview = false
    @State private var showReactNote = false
    @State private var showHidden = false
    @State private var showShape = false
    @State private var showCredits = false
    @State private var showVersions = false
    @State private var showSave = false
    @State private var showShare = false
    @State private var showCatalogue = false
    @State private var showCatalogueCredits = false
    @State private var showFilter = false
    @State private var filterTypes: Set<CatalogPiece.Category> = []
    @State private var filterStyles: Set<String> = []
    @State private var filterBrands: Set<String> = []
    @State private var fitsOnly = false
    @State private var fullScreen = false
    @State private var showHiddenItems = false
    /// The selected piece's bar is showing arrows and turns instead of its actions.
    @State private var nudging = false
    /// "View in your room": the live AR view, and the piece chosen when it opens.
    @State private var showAR = false
    @State private var arInitialPiece: CatalogPiece?
    @State private var planView: PlanViewMode = .floorPlan
    /// The piece just added from the catalogue: highlighted, and offered for Undo in the banner.
    @State private var justPlaced: JustPlaced?
    @State private var highlight: JustPlaced?

    struct JustPlaced: Identifiable, Equatable {
        let id = UUID()
        let placementId: UUID
        let name: String
        let fits: Bool
        let at = Date()
    }

    /// `.ar` is never the stored view: choosing it on the switch opens the camera over the page.
    enum PlanViewMode: Hashable { case floorPlan, model, ar }


    init(room: Room) {
        self.room = room
        _items = Query(Item.live(in: room.id))
        _designs = Query(Design.live(in: room.id))
    }

    private var context: RoomContext { session.context(room, userId: sync.userId) }
    private var isHost: Bool { context.canEditRoom }
    private var units: UnitSystem { room.unitSystem }
    private var sharedDesign: Design? { designs.first { $0.id == room.sharedDesignId } }

    /// The version on screen. Host: the working plan by default. Guest: the shared one.
    private var design: Design? {
        if session.planDesignPicked { return designs.first { $0.id == session.planDesignId } }
        if isHost { return designs.first { !$0.locked } ?? designs.first }
        return sharedDesign ?? designs.first
    }
    private var canEditDesign: Bool { isHost && !(design?.locked ?? false) }
    private var resolved: ResolvedDesign { DesignResolver.resolve(items: items, design: design, room: room) }

    var body: some View {
        let resolved = resolved
        return sheets(chrome(page(resolved), resolved), resolved)
    }

    // MARK: Page

    /// The plan first; then what's in the layout. Choosing a layout, the Plan/3D switch and full
    /// screen sit on the picture; furniture is added from a sheet; a selected piece gets a bar.
    private func page(_ resolved: ResolvedDesign) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    header(resolved).id(Self.roomViewAnchor)
                    sharedBar
                    stage(resolved)
                    notes(resolved)
                    guestReaction
                    if isHost, let design, design.locked {
                        Button("Continue from this version") {
                            let working = DesignActions.continueFrom(design, room: room, existing: designs, sync: sync)
                            pick(working)
                            sync.activity = ActivityEvent(text: "Continuing from \(design.name)", symbol: "doc.on.doc", status: nil)
                        }
                        .buttonStyle(.app(.neutral))
                    }
                    if selected(resolved) == nil { pieceRows(resolved) }
                }
                .pagePadding()
            }
            .onChange(of: scrollRequest) {
                withMotion(Motion.screen, reduceMotion: reduceMotion) { proxy.scrollTo(Self.roomViewAnchor, anchor: .top) }
            }
        }
        .pageBackground()
        .safeAreaInset(edge: .bottom) { selectionBar(resolved) }
    }

    /// The room's bar (Save and Share at the top right) and this tab's own sheets.
    private func chrome<V: View>(_ view: V, _ resolved: ResolvedDesign) -> some View {
        view
            .roomChrome(room) { toolbarActions }
            .onChange(of: selectedPiece) { nudging = false }
            .sheet(isPresented: $showVersions) { versionsSheet }
            .sheet(isPresented: $showSave) {
                SaveVersionSheet(suggested: "Version \(designs.filter { $0.locked && $0.name.hasPrefix("Version") }.count + 1)") { name in
                    guard let design else { return }
                    let v = DesignActions.saveVersion(of: design, named: name, room: room, existing: designs, sync: sync)
                    sync.activity = ActivityEvent(text: "Saved as \(v.name)", symbol: "checkmark", status: nil)
                }
            }
            .sheet(isPresented: $showShare) {
                SharePlanSheet(guest: room.hasGuest ? room.name(of: .guest) : nil, layout: layoutTitle) {
                    guard let design else { return }
                    let shared = DesignActions.share(design, room: room, existing: designs, sync: sync)
                    session.planDesignPicked = true
                    session.planDesignId = shared.id
                    sync.activity = ActivityEvent(text: "Shared with \(room.name(of: .guest))", symbol: "paperplane", status: nil)
                } onInvite: {
                    router.roomTab = .people
                }
            }
            .sheet(isPresented: $showCatalogue) { catalogueSheet(resolved) }
            .fullScreenCover(isPresented: $fullScreen) { fullScreenView(resolved) }
    }

    private func sheets<V: View>(_ view: V, _ resolved: ResolvedDesign) -> some View {
        view
            .sheet(isPresented: $showShape) { ShapeEditorSheet(room: room) }
            .sheet(isPresented: $showHiddenItems) { hiddenSheet(resolved) }
            .sheet(isPresented: $showCredits) { FurnitureCreditsView() }
            #if DEBUG
            .onAppear { if DemoData.show3D { planView = .model } }
            #endif
            .sheet(item: $detailPiece) { piece in
                PieceDetailSheet(piece: piece, units: units, room: room, fits: fitsRoom(piece, in: resolved),
                                 canPlace: isHost && !(design?.locked ?? false)) {
                    detailPiece = nil
                    place(piece)
                } onViewInRoom: {
                    // Close the sheet, then open AR with this piece chosen.
                    detailPiece = nil
                    arInitialPiece = piece
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showAR = true }
                }
            }
            .fullScreenCover(isPresented: $showAR, onDismiss: { arInitialPiece = nil }) {
                arView(resolved)
            }
            .sheet(isPresented: $showCustom) {
                CustomPieceSheet(units: units) { name, w, d, h in
                    let piece = Catalogue.piece(Catalogue.customId(name: name, w: w, d: d, h: h), items: items)!
                    place(piece)
                }
            }
            .sheet(isPresented: $showReactNote) {
                ReactNoteSheet(hostName: room.name(of: .host), initial: reactionTarget?.reactionNote ?? "") { note in
                    if let target = reactionTarget { sync.setReaction(target, ok: false, note: note, as: context.realRole) }
                }
            }
    }

    // MARK: Header

    private func header(_ resolved: ResolvedDesign) -> some View {
        return VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(room.futureUse.isEmpty || room.futureUse == "Still deciding" ? "Proposed layout" : room.futureUse)
                    .font(.sectionTitle).accessibilityAddTraits(.isHeader)
            }
            if isHost && room.futureUse.isEmpty {
                VStack(alignment: .leading, spacing: Space.s) {
                    SectionLabel("What will this room become?")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: Space.s) {
                            ForEach(NewRoomFlow.futureOptions.filter { $0 != "Still deciding" }, id: \.self) { option in
                                AppChip(title: option, isSelected: false) { room.futureUse = option; sync.save(room) }
                            }
                            AppChip(title: "Something else…", isSelected: false) { session.showSettings = true }
                        }
                    }
                    .scrollClipDisabled()
                }
            }
        }
    }

    /// Save and Share, top right: the two things done with a finished layout.
    @ViewBuilder private var toolbarActions: some View {
        if isHost, let design, !design.livePlacements.isEmpty {
            if !design.locked {
                Button("Save") { showSave = true }
                    .font(.buttonCompact)
                    .foregroundStyle(Color.accent)
            }
            Button { showShare = true } label: { ToolbarIcon(symbol: "paperplane") }
                .accessibilityLabel("Share this layout")
        }
    }

    // MARK: The picture

    private func stage(_ resolved: ResolvedDesign) -> some View {
        ZStack {
            if planView == .model {
                // Only one 3D view draws at a time: the room model pauses while AR has the camera.
                Group {
                    if showAR { Color.stage } else { model(resolved) }
                }
                    .aspectRatio(1, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
            } else {
                plan(resolved)
            }
        }
        .overlay(alignment: .topTrailing) { planSwitch(ar: true).padding(Space.s) }
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: Space.s) {
                // Things hidden in this layout, to show one again without scrolling to it.
                let hidden = hiddenEntries(resolved).count
                if hidden > 0 {
                    IconButton(symbol: "eye", label: "Hidden, \(hidden)", filled: true) { showHiddenItems = true }
                }
                IconButton(symbol: "arrow.up.left.and.arrow.down.right", label: "Full screen", filled: true) { fullScreen = true }
            }
            .padding(Space.s)
        }
    }

    private func hiddenEntries(_ resolved: ResolvedDesign) -> [PlanEntry] {
        resolved.entries.filter { $0.style == .hiddenInDesign }
    }

    /// "Hidden": everything taken out of this layout, each with Show.
    private func hiddenSheet(_ resolved: ResolvedDesign) -> some View {
        let hidden = hiddenEntries(resolved)
        return NavigationStack {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(hidden.enumerated()), id: \.element.id) { i, entry in
                        if i > 0 { Hairline(inset: Space.l) }
                        hiddenRow(entry)
                    }
                }
                .card(padding: 0)
                .padding(Space.page)
            }
            .appSheet()
            .appNavigation("Hidden")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showHiddenItems = false } } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        // Closes by itself once the last thing is shown again.
        .onChange(of: hidden.isEmpty) { _, empty in if empty { showHiddenItems = false } }
    }

    private func model(_ resolved: ResolvedDesign) -> some View {
        RoomModelView(room: room, entries: pictured(resolved), showGhosts: true, showsLeavingLabels: false,
                      selectedId: selectedPiece, onSelect: { id in selectedPiece = id },
                      movableIds: movableIds(resolved),
                      onMovePiece: canEditDesign ? { id, x, z, yaw in move(id, x: x, z: z, yaw: yaw, in: resolved) } : nil,
                      highlightId: highlight?.placementId)
    }

    /// "Plan | 3D | AR" on the picture. AR opens the camera full screen and leaves the view as it was.
    private func planSwitch(ar: Bool) -> some View {
        // AR isn't a third view: it's offered for a selected piece, in its bar.
        let options: [(PlanViewMode, String)] = [(.floorPlan, "Plan"), (.model, "3D")]
        return PictureSwitch(options: options, selection: Binding(get: { planView }, set: { new in
            if new == .ar { showAR = true } else { planView = new }
        }))
    }

    /// The plan or 3D room over the whole screen, with the same switch and the same bar.
    private func fullScreenView(_ resolved: ResolvedDesign) -> some View {
        Group {
            if planView == .model {
                model(resolved).ignoresSafeArea()
            } else {
                plan(resolved).padding(.horizontal, Space.m)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.stage.ignoresSafeArea())
        .overlay(alignment: .topLeading) {
            BackButton(label: "Close", symbol: "xmark") { fullScreen = false }
                .padding(.horizontal, Space.l).padding(.top, Space.s)
        }
        .overlay(alignment: .topTrailing) {
            planSwitch(ar: false).padding(.horizontal, Space.l).padding(.top, Space.s)
        }
        .safeAreaInset(edge: .bottom) { selectionBar(resolved) }
    }

    // MARK: Layouts

    /// "Draft" is a state, so the chip can't be read as a button that makes a new layout.
    static let newLayoutName = "Draft"
    static let originalName = "Original"

    /// The host starts on the layout being worked on (it's created with the first change).
    private var onNewLayout: Bool { design == nil && isHost && !session.planDesignPicked }

    private var layoutTitle: String {
        guard let design else { return onNewLayout ? Self.newLayoutName : Self.originalName }
        return design.locked ? design.name : Self.newLayoutName
    }

    /// Which layout the picture shows, on the picture. Opens the list of layouts.
    private var versionCapsule: some View {
        Button { showVersions = true } label: {
            HStack(spacing: Space.xs) {
                // "Layout:" says what the chip is; the name says which one.
                Text("Layout:").foregroundStyle(Color.textSecondary).fixedSize()
                Text(layoutTitle).lineLimit(1)
                Image(systemName: "chevron.down").font(.badge).accessibilityHidden(true)
            }
            .font(.detailStrong)
            .foregroundStyle(Color.textPrimary)
            .padding(.horizontal, Space.m)
            .frame(minHeight: Size.tapTarget - Space.xs)
            .background(Color.surface, in: Capsule())
            .elevation(.card)
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("Layout: \(layoutTitle)")
        .accessibilityHint("Chooses another layout")
    }

    private var versionsSheet: some View {
        let guest = room.name(of: .guest)
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Text("Layout").textRole(.screenTitle).accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    versionRow(Self.originalName, "The room as it is today", isOn: design == nil && !onNewLayout) { pick(nil) }
                    if isHost && !designs.contains(where: { !$0.locked }) {
                        Hairline()
                        versionRow(Self.newLayoutName, "The layout you’re working on", isOn: onNewLayout) {
                            pick(DesignActions.workingDesign(in: room, existing: designs, sync: sync))
                        }
                    }
                    ForEach(designs, id: \.id) { d in
                        Hairline()
                        versionRow(d.locked ? d.name : Self.newLayoutName, versionDetail(d, guest: guest), isOn: design?.id == d.id) { pick(d) }
                    }
                }
            }
            .padding(Space.page)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .appSheet()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func versionDetail(_ d: Design, guest: String) -> String {
        if !d.locked { return "The layout you’re working on" }
        guard d.id == room.sharedDesignId, room.hasGuest else { return "Saved" }
        if d.guestLikes { return "\(guest): looks good" }
        return d.reactionNote == nil ? "Shared with \(guest)" : "\(guest) left a note"
    }

    private func versionRow(_ title: String, _ detail: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            showVersions = false
        } label: {
            HStack(spacing: Space.m) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(title).textRole(.bodyStrong)
                    Text(detail).textRole(.secondary)
                }
                Spacer()
                if isOn { Image(systemName: "checkmark").font(.button).foregroundStyle(Color.accent).accessibilityHidden(true) }
            }
            .padding(.vertical, Space.m)
            .frame(minHeight: Size.row + Space.l)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }

    private func pick(_ d: Design?) {
        session.planDesignPicked = true
        session.planDesignId = d?.id
        selectedPiece = nil
    }

    // MARK: Plan

    private func plan(_ resolved: ResolvedDesign) -> some View {
        // The piece just placed pulses for a moment (a steady outline with Reduce Motion).
        TimelineView(.animation(paused: highlight == nil || reduceMotion)) { time in
            planView(resolved, glow: glow(at: time.date))
        }
    }

    /// 0…1…0 twice over 1.6 s after a piece is placed; 0 afterwards and with Reduce Motion.
    private func glow(at date: Date) -> Double {
        guard let h = highlight, !reduceMotion else { return 0 }
        let t = date.timeIntervalSince(h.at)
        guard t < 1.6 else { return 0 }
        return sin(t / 0.8 * .pi).magnitude
    }

    /// What the plan and 3D views draw: hidden things are left out (the eye button lists them).
    private func pictured(_ resolved: ResolvedDesign) -> [PlanEntry] {
        resolved.entries.filter { $0.style != .hiddenInDesign }
    }

    private func planView(_ resolved: ResolvedDesign, glow: Double) -> some View {
        return FloorPlanView(
            room: room, entries: pictured(resolved), showGhosts: true,
            selectedId: selectedPiece, highlightId: highlight?.placementId, glow: glow,
            onSelect: { id in selectedPiece = id },
            onMovePiece: canEditDesign ? { id, x, z in move(id, x: x, z: z, yaw: nil, in: resolved) } : nil,
            movableIds: movableIds(resolved))
            // Clear of the layout name and the Plan/3D switch, which sit on the card's top edge.
            .padding(.top, Size.tapTarget)
            .card(padding: Space.l, radius: Radius.cardLarge)
    }

    // MARK: Moving things

    /// What the host can drag: pieces placed in the plan and everything that's staying in the room.
    private func movableIds(_ resolved: ResolvedDesign) -> Set<UUID> {
        guard canEditDesign else { return [] }
        return Set(resolved.entries.filter { !$0.isGhost }.map(\.id))
    }

    /// The plan changes go to: the version on screen, or "Proposed layout" when looking at the
    /// room as it is now (that view itself never changes).
    private func editTarget() -> Design {
        let target = canEditDesign && design != nil ? design! : DesignActions.workingDesign(in: room, existing: designs, sync: sync)
        if target.id != design?.id { pick(target) }
        return target
    }

    /// Moves (and with `yaw`, turns) a placed piece or a thing that's already in the room.
    private func move(_ id: UUID, x: Double, z: Double, yaw: Double?, in resolved: ResolvedDesign) {
        if let p = resolved.pieces.first(where: { $0.placement.id == id })?.placement {
            if let yaw { DesignActions.place(p, x: x, z: z, yawDeg: yaw, sync: sync) } else { DesignActions.move(p, x: x, z: z, sync: sync) }
        } else if let item = items.first(where: { $0.id == id }), let entry = resolved.entries.first(where: { $0.id == id }) {
            let turn = yaw ?? entry.yawDeg
            let c = PlacementCheck.constrain(x: x, z: z, w: item.widthCm, d: item.depthCm, yaw: turn, room: room, snap: 0)
            let switching = design == nil
            let target = editTarget()
            DesignActions.placeItem(item, in: target, x: c.x, z: c.z, yawDeg: turn, sync: sync)
            selectedPiece = id
            if switching {
                sync.activity = ActivityEvent(text: "Moved the \(item.name.lowercased()) in \(target.name)", symbol: "arrow.up.and.down.and.arrow.left.and.right", status: nil)
            }
        }
    }

    // MARK: Selected piece

    /// What's selected and can be changed: a piece placed in this layout, or an object in the room.
    private enum Selected {
        case piece(PlanEntry, DesignPlacement, CatalogPiece)
        case item(PlanEntry, Item)
    }

    private func selected(_ resolved: ResolvedDesign) -> Selected? {
        guard canEditDesign, let id = selectedPiece else { return nil }
        if let entry = resolved.entries.first(where: { $0.id == id && $0.style == .newPiece }),
           let p = resolved.pieces.first(where: { $0.placement.id == id }) {
            return .piece(entry, p.placement, p.piece)
        }
        if let entry = resolved.entries.first(where: { $0.id == id && $0.style != .newPiece && !$0.isGhost }),
           let item = items.first(where: { $0.id == id }) {
            return .item(entry, item)
        }
        return nil
    }

    /// The selected piece's actions, in a bar at the bottom (like "2 selected" on Sort). "Nudge"
    /// swaps the actions for arrows and turns, for moving without dragging.
    @ViewBuilder private func selectionBar(_ resolved: ResolvedDesign) -> some View {
        if let s = selected(resolved) {
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(spacing: Space.s) {
                    Text(barName(s)).textRole(.bodyStrong).lineLimit(1)
                    Text(barTag(s)).textRole(.secondary)
                    Spacer(minLength: Space.s)
                    Button("Done") { if nudging { nudging = false } else { selectedPiece = nil } }
                        .font(.buttonCompact)
                        .foregroundStyle(Color.accent)
                        .frame(minHeight: Size.tapTarget)
                        .buttonStyle(.plain)
                }
                if case .piece(let entry, _, _) = s, let problem = entry.problem {
                    Label(problem, systemImage: "exclamationmark.triangle").font(.detailStrong).foregroundStyle(Color.danger)
                }
                HStack(alignment: .top, spacing: 0) {
                    if nudging { nudgeButtons(s, resolved) } else { actionButtons(s, resolved) }
                }
            }
            .card(padding: Space.l)
            .padding(.horizontal, Space.m)
            .padding(.bottom, Space.s)
        }
    }

    private func barName(_ s: Selected) -> String {
        switch s {
        case .piece(_, _, let piece): piece.name
        case .item(_, let item): item.name
        }
    }

    private func barTag(_ s: Selected) -> String {
        switch s {
        case .piece: "New"
        case .item(let entry, _): entry.style == .moved ? "Moved" : ""
        }
    }

    @ViewBuilder private func actionButtons(_ s: Selected, _ resolved: ResolvedDesign) -> some View {
        switch s {
        case .piece(_, let placement, let piece):
            barAction("Rotate", "arrow.clockwise") { DesignActions.rotate(placement, by: 90, piece: piece, room: room, sync: sync) }
            barAction("Nudge", "arrow.up.and.down.and.arrow.left.and.right") { nudging = true }
            if !DeviceCapabilities.isSimulator {
                // See this piece at its real size in the room, through the camera.
                barAction("View in AR", "arkit") {
                    arInitialPiece = piece
                    if fullScreen {
                        fullScreen = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { showAR = true }
                    } else {
                        showAR = true
                    }
                }
            }
            barAction("Remove", "trash", tone: .brick) {
                DesignActions.remove(placement, sync: sync)
                selectedPiece = nil
            }
        case .item(let entry, let item):
            barAction("Rotate", "arrow.clockwise") {
                move(item.id, x: entry.xCm, z: entry.zCm, yaw: PlacementCheck.snapYaw(entry.yawDeg + 90), in: resolved)
            }
            barAction("Nudge", "arrow.up.and.down.and.arrow.left.and.right") { nudging = true }
            barAction("Put back", "arrow.uturn.backward") {
                if let design { DesignActions.clearPlacement(for: item, in: design, sync: sync) }
            }
            .disabled(entry.style != .moved || design == nil)
            .opacity(entry.style == .moved && design != nil ? 1 : Opacity.disabled)
            barAction("Hide", "eye.slash") {
                let target = editTarget()
                DesignActions.hide(item, in: target, at: entry, sync: sync)
                selectedPiece = nil
                sync.activity = ActivityEvent(text: "Hid the \(item.name.lowercased())", symbol: "eye.slash", status: nil)
            }
        }
    }

    @ViewBuilder private func nudgeButtons(_ s: Selected, _ resolved: ResolvedDesign) -> some View {
        switch s {
        case .piece(_, let placement, let piece):
            barAction("", "arrow.left", label: "Move left") { DesignActions.move(placement, x: placement.xCm - 10, z: placement.zCm, sync: sync) }
            barAction("", "arrow.up", label: "Move toward the back wall") { DesignActions.move(placement, x: placement.xCm, z: placement.zCm - 10, sync: sync) }
            barAction("", "arrow.down", label: "Move toward the front") { DesignActions.move(placement, x: placement.xCm, z: placement.zCm + 10, sync: sync) }
            barAction("", "arrow.right", label: "Move right") { DesignActions.move(placement, x: placement.xCm + 10, z: placement.zCm, sync: sync) }
            barAction("", "arrow.counterclockwise", label: "Turn 15 degrees left") { DesignActions.rotate(placement, by: -15, piece: piece, room: room, sync: sync) }
            barAction("", "arrow.clockwise", label: "Turn 15 degrees right") { DesignActions.rotate(placement, by: 15, piece: piece, room: room, sync: sync) }
        case .item(let entry, let item):
            barAction("", "arrow.left", label: "Move left") { move(item.id, x: entry.xCm - 10, z: entry.zCm, yaw: entry.yawDeg, in: resolved) }
            barAction("", "arrow.up", label: "Move toward the back wall") { move(item.id, x: entry.xCm, z: entry.zCm - 10, yaw: entry.yawDeg, in: resolved) }
            barAction("", "arrow.down", label: "Move toward the front") { move(item.id, x: entry.xCm, z: entry.zCm + 10, yaw: entry.yawDeg, in: resolved) }
            barAction("", "arrow.right", label: "Move right") { move(item.id, x: entry.xCm + 10, z: entry.zCm, yaw: entry.yawDeg, in: resolved) }
            barAction("", "arrow.counterclockwise", label: "Turn 15 degrees left") {
                move(item.id, x: entry.xCm, z: entry.zCm, yaw: PlacementCheck.snapYaw(entry.yawDeg - 15), in: resolved)
            }
            barAction("", "arrow.clockwise", label: "Turn 15 degrees right") {
                move(item.id, x: entry.xCm, z: entry.zCm, yaw: PlacementCheck.snapYaw(entry.yawDeg + 15), in: resolved)
            }
        }
    }

    /// A round icon with its name under it, the same as the decisions in Sort's "selected" bar.
    private func barAction(_ title: String, _ symbol: String, tone: Tone? = nil, label: String? = nil,
                           action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: Space.xs) {
                Image(systemName: symbol)
                    .font(.button)
                    .dynamicTypeSize(...Size.iconTypeLimit)
                    .foregroundStyle(tone?.icon ?? Color.textPrimary)
                    .frame(width: Size.tapTarget, height: Size.tapTarget)
                    .background(tone?.tint ?? Color.surfaceMuted, in: Circle())
                    .accessibilityHidden(true)
                if !title.isEmpty {
                    Text(title).font(.badge).foregroundStyle(Color.textPrimary).lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label ?? title)
    }

    @ViewBuilder private func notes(_ resolved: ResolvedDesign) -> some View {
        let bad = resolved.problems.count
        if bad > 0 {
            NoteBar(text: "\(bad) placement\(bad == 1 ? " needs" : "s need") a look: something changed underneath.",
                    symbol: "exclamationmark.triangle", tone: .warning)
        }
        if let design, isHost {
            ForEach(resolved.conflicts) { item in
                NoteBar(text: "You moved the \(item.name.lowercased()) in \(design.name), but it’s now marked \(item.status.shortLabel).",
                        symbol: "exclamationmark.triangle", tone: .warning) {
                    if !design.locked {
                        Button("Remove") { DesignActions.clearPlacement(for: item, in: design, sync: sync) }.frame(minHeight: Size.tapTarget)
                    }
                }
            }
        }
    }

    // MARK: Reaction

    /// What the guest reacts to: the shared version, else the one on screen.
    private var reactionTarget: Design? { sharedDesign ?? design }

    /// The owner's side: what was shared, and the other person's answer once there is one.
    @ViewBuilder private var sharedBar: some View {
        if isHost, room.hasGuest, let shared = sharedDesign {
            let guest = room.name(of: .guest)
            NoteBar(text: shared.guestLikes ? "\(guest): looks good"
                    : shared.reactionNote.map { "\(guest): one thing — “\($0)”" } ?? "“\(shared.name)” shared with \(guest). Waiting for a reply.",
                    symbol: "paperplane")
        }
    }

    /// The other person's side: the layout shared with them, and their two answers.
    @ViewBuilder private var guestReaction: some View {
        if !isHost, let target = reactionTarget, !session.previewAsGuest || !room.guestHasJoined {
            VStack(alignment: .leading, spacing: Space.m) {
                if target.id == sharedDesign?.id {
                    Text("\(room.name(of: .host)) shared “\(target.name)” with you.").textRole(.secondary)
                }
                Button { sync.setReaction(target, ok: true, note: nil, as: context.realRole) } label: {
                    Label("Looks good", systemImage: "checkmark")
                }
                .buttonStyle(.app(target.likes(context.realRole) ? .primary : .neutral))
                .accessibilityAddTraits(target.likes(context.realRole) ? .isSelected : [])
                Button { showReactNote = true } label: { Label("One thing…", systemImage: "text.bubble") }
                    .buttonStyle(.app(target.reactionNote != nil ? .primary : .neutral))
            }
        }
    }

    // MARK: Guest list

    /// Everything in the layout, like Sort's list: tap a row to select that piece on the plan.
    /// Objects that are leaving the room come last, greyed, with their Sort decision.
    private func pieceRows(_ resolved: ResolvedDesign) -> some View {
        let staying = resolved.entries.filter { !$0.isGhost }
        let all = staying + resolved.entries.filter { $0.isGhost && $0.style != .hiddenInDesign }
        return VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.m) {
                // The layout whose furniture is listed here; tapping it chooses another.
                versionCapsule
                Spacer()
                if isHost && !(design?.locked ?? false) {
                    Button { showCatalogue = true } label: { Label("Add furniture", systemImage: "plus") }
                        .font(.buttonCompact)
                        .foregroundStyle(Color.accent)
                        .frame(minHeight: Size.tapTarget)
                        .buttonStyle(.plain)
                }
            }
            if !all.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(all.enumerated()), id: \.element.id) { i, entry in
                        if i > 0 { Hairline(inset: Space.l) }
                        entryRow(entry, resolved)
                    }
                }
                .card(padding: 0)
            }
        }
    }

    /// Something hidden in this layout, with "Show" for whoever can edit it.
    private func hiddenRow(_ entry: PlanEntry) -> some View {
        let item = items.first { $0.id == entry.id }
        return HStack(spacing: Space.m) {
            if let item { ItemThumb(item: item).opacity(0.55) }
            Text(entry.name).textRole(.bodyStrong).foregroundStyle(Color.textSecondary)
            Spacer(minLength: Space.s)
            if canEditDesign, let item, let design {
                Button("Show") {
                    DesignActions.unhide(item, in: design, sync: sync)
                    sync.activity = ActivityEvent(text: "Showing the \(item.name.lowercased()) again", symbol: "eye", status: nil)
                }
                .font(.buttonCompact)
                .foregroundStyle(Color.accent)
                .frame(minHeight: Size.tapTarget)
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
        .frame(minHeight: Size.row)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.name), hidden")
    }

    private func entryRow(_ entry: PlanEntry, _ resolved: ResolvedDesign) -> some View {
        let item = items.first { $0.id == entry.id }
        let piece = resolved.pieces.first { $0.placement.id == entry.id }?.piece
        return Button {
            selectedPiece = selectedPiece == entry.id ? nil : entry.id
            if selectedPiece != nil { scrollRequest += 1 }
        } label: {
            HStack(spacing: Space.m) {
                if let item {
                    ItemThumb(item: item)
                } else if let piece {
                    PieceImage(piece: piece, room: room)
                        .frame(width: Size.thumbnail, height: Size.thumbnail)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
                }
                Text(entry.name).textRole(.bodyStrong).multilineTextAlignment(.leading)
                Spacer(minLength: Space.s)
                if entry.isGhost, let item, room.leaves(item) {
                    StatusTag(item: item, room: room, me: context.me)
                } else if entry.style == .newPiece {
                    AppTag(kind: .tone(.sage), text: "New")
                } else if entry.style == .moved {
                    AppTag(kind: .neutral, text: "Moved")
                }
            }
            .padding(.horizontal, Space.l)
            .padding(.vertical, Space.m)
            .frame(minHeight: Size.row)
            .background(entry.id == selectedPiece ? Tone.sage.fill.opacity(0.45) : Color.clear)
            .opacity(entry.isGhost ? 0.55 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(entry.isGhost)
        .accessibilityLabel(entry.spokenName)
        .accessibilityAddTraits(entry.id == selectedPiece ? [.isSelected] : [])
    }

    // MARK: Adding furniture

    /// The catalogue, behind "Add furniture". Tapping a piece adds it and closes the sheet.
    private func catalogueSheet(_ resolved: ResolvedDesign) -> some View {
        ScrollView {
            catalogue(resolved) { piece in
                showCatalogue = false
                place(piece)
            }
            .padding(Space.page)
        }
        .scrollDismissesKeyboard(.interactively)
        .appSheet()
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showCatalogueCredits) { FurnitureCreditsView() }
        .sheet(isPresented: $showFilter) { filterSheet(resolved) }
    }

    /// Closes the catalogue, then opens something else once it has gone.
    private func afterCatalogue(_ action: @escaping () -> Void) {
        showCatalogue = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: action)
    }

    // MARK: Catalogue

    /// Kinds of furniture the room's planned use needs ("Home office" → desks, seating…), first.
    private var suggestedKinds: [CatalogPiece.Category] { CatalogPiece.Category.suggested(for: room.futureUse) }

    /// The Type filter: the furniture kinds, A to Z.
    private var typeOptions: [CatalogPiece.Category] {
        CatalogPiece.Category.furniture.sorted { $0.label.localizedCompare($1.label) == .orderedAscending }
    }

    /// Catalogue pieces of the kinds this room's planned use needs, in that order.
    private var suggestedPieces: [CatalogPiece] {
        let kinds = suggestedKinds
        return Catalogue.pieces.filter { kinds.contains($0.category) }
            .sorted { (kinds.firstIndex(of: $0.category) ?? 0) < (kinds.firstIndex(of: $1.category) ?? 0) }
    }

    /// The other catalogue pieces.
    private var otherPieces: [CatalogPiece] {
        let kinds = suggestedKinds
        return Catalogue.pieces.filter { !kinds.contains($0.category) }
    }

    /// Custom pieces already used in this room's designs.
    private var customPieces: [CatalogPiece] {
        Array(Set(designs.flatMap(\.livePlacements).compactMap(\.catalogId).filter { $0.hasPrefix("custom|") }))
            .sorted().compactMap { Catalogue.piece($0, items: items) }
    }

    /// Shown in sections ("For your home office", "Everything else", "Custom pieces") when nothing
    /// is filtered or searched for.
    private var catalogueIsSectioned: Bool { filterCount == 0 && !searching && !suggestedKinds.isEmpty }

    private var searching: Bool { !search.trimmed.isEmpty }

    private var catalogueChoices: [CatalogPiece] {
        if searching {
            let words = search.lowercased().split(separator: " ").map(String.init)
            let pool = Catalogue.pieces + items.filter { !room.leaves($0) && !$0.category.isFlat }.map(Catalogue.existing)
            return pool.filter { piece in
                let text = [piece.name, piece.brand ?? "", piece.kind.label, piece.category.label, piece.style].joined(separator: " ").lowercased()
                return words.allSatisfy { text.contains($0) }
            }
        }
        var seen = Set<String>()
        guard !filterTypes.isEmpty else {
            // The whole catalogue: suggested pieces first, then the rest, then custom pieces.
            return (suggestedPieces + Catalogue.pieces + customPieces).filter { seen.insert($0.id).inserted }
        }
        // Types chosen: each one's pieces, in A to Z type order.
        return typeOptions.filter { filterTypes.contains($0) }
            .flatMap { type in Catalogue.pieces.filter { $0.category == type } }
            .filter { seen.insert($0.id).inserted }
    }

    /// True when a piece fits on free floor somewhere in this version of the room (around the
    /// furniture that's staying and pieces already placed) and under the ceiling.
    private func fitsRoom(_ piece: CatalogPiece, in resolved: ResolvedDesign, floor: FreeFloor? = nil) -> Bool {
        let W = Double(room.widthCm), L = Double(room.lengthCm)
        if piece.isFlat { return (piece.w <= W && piece.d <= L) || (piece.d <= W && piece.w <= L) }
        let free = floor ?? FreeFloor(room: room, obstacles: resolved.entries.filter { !$0.isGhost && !$0.isFlat }.map(\.footprint))
        return free.fits(w: piece.w, d: piece.d, h: piece.h)
    }

    // MARK: Filtering the catalogue

    private var styleOptions: [String] { Array(Set(Catalogue.pieces.map(\.style).filter { !$0.isEmpty })).sorted() }
    private var brandOptions: [String] { Array(Set(Catalogue.pieces.compactMap(\.brand))).sorted() }
    /// Filters chosen on purpose (the suggested furniture shown at first isn't one).
    private var filterCount: Int { filterTypes.count + filterStyles.count + filterBrands.count + (fitsOnly ? 1 : 0) }

    /// The pieces to show, each with whether it fits in the room right now. Pieces that don't fit
    /// stay in the list, greyed, unless "Only what fits this room" is on.
    private func cataloguePieces(_ resolved: ResolvedDesign) -> [(piece: CatalogPiece, fits: Bool)] {
        let all = catalogueChoices.filter { p in
            (filterStyles.isEmpty || filterStyles.contains(p.style))
                && (filterBrands.isEmpty || (p.brand.map { filterBrands.contains($0) } ?? false))
        }
        // Copies of things already here and your own pieces always fit: they're already yours.
        let checksFit = true
        let floor = FreeFloor(room: room, obstacles: resolved.entries.filter { !$0.isGhost && !$0.isFlat }.map(\.footprint))
        let rows = all.map { p in
            (piece: p, fits: !checksFit || p.source != .catalogue || fitsRoom(p, in: resolved, floor: floor))
        }
        return fitsOnly ? rows.filter { $0.fits } : rows
    }

    /// "Filter 2" and "+ Custom piece", then each filter in use as a pill that removes it, then
    /// how many pieces match (not while the catalogue is in sections).
    private func filterRow(count: Int) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                Button { showFilter = true } label: {
                    Label(filterCount > 0 ? "Filter \(filterCount)" : "Filter", systemImage: "line.3.horizontal.decrease")
                }
                .buttonStyle(.app(.neutral, size: .compact, width: .hug))
                Spacer(minLength: Space.s)
                Button { afterCatalogue { showCustom = true } } label: { Label("Custom piece", systemImage: "plus") }
                    .font(.buttonCompact)
                    .foregroundStyle(Color.accent)
                    .frame(minHeight: Size.tapTarget)
                    .buttonStyle(.plain)
            }
            if filterCount > 0 {
                FlowLayout(spacing: Space.s) {
                    ForEach(typeOptions.filter { filterTypes.contains($0) }, id: \.self) { type in
                        removablePill(type.label) { filterTypes.remove(type) }
                    }
                    ForEach(filterStyles.sorted(), id: \.self) { s in removablePill(s) { filterStyles.remove(s) } }
                    ForEach(filterBrands.sorted(), id: \.self) { b in removablePill(b) { filterBrands.remove(b) } }
                    if fitsOnly { removablePill("Fits this room") { fitsOnly = false } }
                }
            }
            if !catalogueIsSectioned {
                Text("\(count) \(count == 1 ? "piece" : "pieces")").textRole(.secondary)
            }
        }
    }

    private func removablePill(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.xs) {
                Text(title)
                Image(systemName: "xmark").font(.badge).accessibilityHidden(true)
            }
        }
        .buttonStyle(AppChipStyle(isSelected: false))
        .accessibilityLabel("Remove filter: \(title)")
    }

    /// Every filter in one sheet: pills choose in place, and the button says how many pieces match.
    private func filterSheet(_ resolved: ResolvedDesign) -> some View {
        let count = cataloguePieces(resolved).count
        return ScrollView {
            VStack(alignment: .leading, spacing: Space.xl) {
                HStack {
                    Text("Filter").textRole(.screenTitle).accessibilityAddTraits(.isHeader)
                    Spacer()
                    if filterCount > 0 {
                        Button("Clear all") {
                            filterTypes = []
                            filterStyles = []
                            filterBrands = []
                            fitsOnly = false
                        }
                        .font(.buttonCompact)
                        .foregroundStyle(Color.accent)
                        .frame(minHeight: Size.tapTarget)
                        .buttonStyle(.plain)
                    }
                }
                filterGroup("Type") {
                    ForEach(typeOptions, id: \.self) { type in
                        AppChip(title: type.label, isSelected: filterTypes.contains(type)) {
                            if filterTypes.contains(type) { filterTypes.remove(type) } else { filterTypes.insert(type) }
                        }
                    }
                }
                filterGroup("Style") {
                    ForEach(styleOptions, id: \.self) { style in
                        AppChip(title: style, isSelected: filterStyles.contains(style)) {
                            if filterStyles.contains(style) { filterStyles.remove(style) } else { filterStyles.insert(style) }
                        }
                    }
                }
                if brandOptions.count > 1 {
                    filterGroup("Brand") {
                        ForEach(brandOptions, id: \.self) { brand in
                            AppChip(title: brand, isSelected: filterBrands.contains(brand)) {
                                if filterBrands.contains(brand) { filterBrands.remove(brand) } else { filterBrands.insert(brand) }
                            }
                        }
                    }
                }
                ToggleRow(title: "Only what fits this room", isOn: $fitsOnly)
                Button("Show \(count) \(count == 1 ? "piece" : "pieces")") { showFilter = false }
                    .buttonStyle(.app(.primary))
            }
            .padding(Space.page)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .appSheet()
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private func filterGroup<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SectionLabel(title)
            FlowLayout(spacing: Space.s) { content() }
        }
    }

    private func catalogue(_ resolved: ResolvedDesign, onPlace: @escaping (CatalogPiece) -> Void) -> some View {
        let rows = cataloguePieces(resolved)

        return VStack(alignment: .leading, spacing: Space.m) {
            Text("Add furniture").textRole(.screenTitle).accessibilityAddTraits(.isHeader)
            TextField("Search furniture", text: $search,
                      prompt: Text("Search, like “desk” or “lamp”").foregroundStyle(Color.textSecondary))
                .textFieldStyle(.app)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .overlay(alignment: .trailing) {
                    if searching {
                        Button { search = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Color.textSecondary)
                                .frame(width: Size.tapTarget, height: Size.tapTarget)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .accessibilityLabel("Search furniture")
            filterRow(count: rows.count)

            if rows.isEmpty {
                Text(emptyCatalogueText(allCount: rows.count)).textRole(.secondary)
            } else if catalogueIsSectioned {
                let suggested = Set(suggestedPieces.map(\.id)), others = Set(otherPieces.map(\.id))
                let sections: [(title: String, rows: [(piece: CatalogPiece, fits: Bool)])] = [
                    ("For your \(room.futureUse.trimmed.lowercased())", rows.filter { suggested.contains($0.piece.id) }),
                    ("Everything else", rows.filter { others.contains($0.piece.id) }),
                    ("Custom pieces", rows.filter { $0.piece.source == .custom }),
                ]
                ForEach(sections.filter { !$0.rows.isEmpty }, id: \.title) { section in
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel(section.title)
                        pieceGrid(section.rows, onPlace: onPlace)
                    }
                    .padding(.top, Space.s)
                }
            } else {
                pieceGrid(rows, onPlace: onPlace)
            }
            Button { showCatalogueCredits = true } label: {
                HStack {
                    Text("Furniture credits").textRole(.body)
                    Spacer()
                    RowChevron()
                }
                .frame(minHeight: Size.row)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func pieceGrid(_ rows: [(piece: CatalogPiece, fits: Bool)], onPlace: @escaping (CatalogPiece) -> Void) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: Space.m)], spacing: Space.m) {
            ForEach(rows, id: \.piece.id) { row in
                PieceCard(piece: row.piece, units: units, room: room, fits: row.fits,
                          onDetails: { afterCatalogue { detailPiece = row.piece } }) { onPlace(row.piece) }
            }
        }
    }

    private func emptyCatalogueText(allCount: Int) -> String {
        if searching && allCount == 0 { return "No furniture matches “\(search.trimmed)”." }
        return filterCount > 0 ? "Nothing matches these filters." : "Nothing here yet."
    }

    /// The live AR view, showing this plan version. Moves made there save to the plan.
    private func arView(_ resolved: ResolvedDesign) -> some View {
        let plan = resolved.pieces.map {
            ARPlanPiece(id: $0.placement.id, piece: $0.piece, x: $0.placement.xCm, z: $0.placement.zCm, yaw: $0.placement.yawDeg)
        }
        let selected = selectedPiece.flatMap { id in resolved.pieces.first { $0.placement.id == id }?.piece }
        // Real things the plan changes: outlined if they're leaving, marked where they'll move to.
        let markers: [ARMarker] = resolved.entries.compactMap { e in
            let kind: ARMarker.Kind
            switch e.style {
            case .leaving: kind = .leaving
            case .moved: kind = .movesHere
            default: return nil
            }
            return ARMarker(id: e.id, kind: kind, name: e.name, x: e.xCm, z: e.zCm, yaw: e.yawDeg,
                            w: e.widthCm, d: e.depthCm, h: e.heightCm ?? 75)
        }
        // Opened for one piece ("View in AR"): only that piece is offered and shown, so the room
        // isn't filled with the rest of the layout.
        let solo = arInitialPiece
        return ARRoomView(
            room: room, choices: solo.map { [$0] } ?? arChoices, initialPiece: arInitialPiece ?? selected,
            plan: solo.map { only in plan.filter { $0.piece.id == only.id } } ?? plan,
            markers: solo == nil ? markers : [], canEdit: canEditDesign,
            onMove: { id, x, z, yaw in
                guard let p = resolved.pieces.first(where: { $0.placement.id == id }) else { return }
                // Same rules as dragging in the plan: inside the walls, square to 15°.
                let c = PlacementCheck.constrain(x: x, z: z, w: p.piece.w, d: p.piece.d, yaw: yaw, room: room, snap: 0)
                DesignActions.place(p.placement, x: c.x, z: c.z, yawDeg: yaw, sync: sync)
            },
            onRemove: { id in
                if let p = resolved.pieces.first(where: { $0.placement.id == id })?.placement { DesignActions.remove(p, sync: sync) }
            },
            onAdd: { piece, x, z, yaw in
                guard isHost else { return nil }
                let target = canEditDesign && design != nil ? design! : DesignActions.workingDesign(in: room, existing: designs, sync: sync)
                if target.id != design?.id { pick(target) }
                let (placement, _) = DesignActions.addPiece(piece, to: target, room: room, items: items, zone: nil, sync: sync)
                let c = PlacementCheck.constrain(x: x, z: z, w: piece.w, d: piece.d, yaw: yaw, room: room, snap: 0)
                DesignActions.place(placement, x: c.x, z: c.z, yawDeg: yaw, sync: sync)
                return placement.id
            })
    }

    /// What can be placed in AR: pieces already in this plan first, then the catalogue.
    private var arChoices: [CatalogPiece] {
        let inPlan = resolved.pieces.map(\.piece)
        var seen = Set<String>()
        return (inPlan + Catalogue.pieces).filter { seen.insert($0.id).inserted }
    }

    static let roomViewAnchor = "room-view"

    /// Places a piece, then makes it obvious: back up to the room, the piece selected and
    /// highlighted, and a banner ("Added Armchair. Drag it to move it.", with Undo).
    private func place(_ piece: CatalogPiece) {
        let target = canEditDesign && design != nil ? design! : DesignActions.workingDesign(in: room, existing: designs, sync: sync)
        if target.id != design?.id { pick(target) }
        let (placement, fits) = DesignActions.addPiece(piece, to: target, room: room, items: items, zone: nil, sync: sync)
        selectedPiece = placement.id
        let added = JustPlaced(placementId: placement.id, name: piece.name, fits: fits)
        highlight = added
        scrollRequest += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { if highlight?.id == added.id { highlight = nil } }
    }
}

// MARK: - Pieces

/// A piece in the catalogue: its picture, name and size. Tap it to see it bigger (and in 3D)
/// before adding it; "Add" puts it straight in the plan.
private struct PieceCard: View {
    let piece: CatalogPiece
    let units: UnitSystem
    let room: Room
    /// False when there's no free floor for it right now: shown greyed, and it can't be added.
    var fits = true
    /// The piece's details: a big picture, 3D, and "Add to the plan".
    var onDetails: () -> Void
    var onPlace: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Button(action: onPlace) {
                VStack(alignment: .leading, spacing: Space.s) {
                    ZStack(alignment: .topLeading) {
                        PieceImage(piece: piece, room: room)
                            .frame(maxWidth: .infinity)
                            .aspectRatio(1.1, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.thumb))
                    }
                    Text(piece.name).font(.detailStrong).foregroundStyle(Color.textPrimary)
                        .multilineTextAlignment(.leading)
                    Text(units.dims(piece.w, piece.d, piece.h)).font(.detail).foregroundStyle(Color.textSecondary)
                    if let brand = piece.brand {
                        Text(brand).font(.detail).foregroundStyle(Color.textSecondary)
                    } else {
                        Text(piece.style).font(.detail).foregroundStyle(Color.textSecondary)
                    }
                    if !fits { AppTag(kind: .neutral, text: "Doesn’t fit") }
                }
                .opacity(fits ? 1 : 0.5)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .disabled(!fits)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(piece.name), \(units.dims(piece.w, piece.d, piece.h))")
            .accessibilityHint("Adds it to the layout")
            .accessibilityAddTraits(.isButton)
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card(padding: Space.m, radius: Radius.tile)
        .contextMenu {
            Button("Add to the plan", systemImage: "plus", action: onPlace)
            Button("Details", systemImage: "info.circle", action: onDetails)
        }
    }
}

/// Picture of a piece: a product photo or a picture of its 3D model for catalogue furniture, the
/// scan's photo or a crop of the room photo for things already here, else its kind's icon.
private struct PieceImage: View {
    let piece: CatalogPiece
    let room: Room
    @Environment(SyncEngine.self) private var sync

    var body: some View {
        let _ = PieceImages.shared.revision
        if let picture = PieceImages.shared.image(for: piece) {
            ZStack {
                Color(red: 0.95, green: 0.94, blue: 0.92)
                Image(uiImage: picture).resizable().scaledToFit()
            }
        } else if case .existing(let id) = piece.source, let item = room.liveItems.first(where: { $0.id == id }) {
            if let own = ItemPhotos.image(of: item) {
                Image(uiImage: own).resizable().scaledToFill()
            } else if sync.isLoadingPhoto(of: item) {
                ItemPhotoLoading()
            } else if let x = item.pinX, let y = item.pinY,
                      let crop = PhotoCrops.crop(roomId: room.id, photo: item.pinPhoto, at: CGPoint(x: x, y: y), revision: sync.photoRevision) {
                Image(uiImage: crop).resizable().scaledToFill()
            } else {
                CategoryGlyph(category: piece.kind, colorHex: piece.colorHex, glyph: .medium)
            }
        } else if piece.model != nil {
            ZStack {
                CategoryGlyph(category: piece.kind, colorHex: piece.colorHex, glyph: .medium)
                ProgressView().tint(Color.iconNeutral)
            }
        } else {
            CategoryGlyph(category: piece.kind, colorHex: piece.colorHex, glyph: .medium)
        }
    }
}

/// A piece up close: a big picture, its 3D model to turn around, its size and whether it fits,
/// where to see the real product, and "Add to the plan".
private struct PieceDetailSheet: View {
    let piece: CatalogPiece
    let units: UnitSystem
    let room: Room
    let fits: Bool
    let canPlace: Bool
    var onPlace: () -> Void
    /// "View in your room" (opens AR with this piece chosen, lined up with the plan).
    var onViewInRoom: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showCredits = false
    @State private var mode: Mode = .picture
    @State private var scene: SCNScene?

    private enum Mode: Hashable { case picture, threeD }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    Group {
                        if mode == .threeD, let scene {
                            SceneView(scene: scene, options: [.allowsCameraControl, .autoenablesDefaultLighting])
                                .accessibilityLabel("3D model of the \(piece.name). Drag to turn it.")
                        } else {
                            PieceImage(piece: piece, room: room)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .aspectRatio(1, contentMode: .fit)
                    .background(Color(red: 0.95, green: 0.94, blue: 0.92))
                    .clipShape(RoundedRectangle(cornerRadius: Radius.card))
                    .overlay(alignment: .topTrailing) {
                        if piece.model != nil {
                            PictureSwitch(options: [(Mode.picture, "Photo"), (Mode.threeD, "3D")], selection: $mode)
                                .padding(Space.s)
                        }
                    }
                    if mode == .threeD {
                        Text("Drag to turn it around; pinch to zoom.").textRole(.hint)
                    } else if piece.model != nil && !PieceImages.shared.isProductPhoto(piece) {
                        Text("Picture of its 3D model, at its real proportions.").textRole(.hint)
                    }

                    HStack(alignment: .firstTextBaseline) {
                        Text(piece.brand ?? (piece.source == .custom ? "Custom piece" : piece.credit == nil ? "Already here" : piece.style))
                            .font(.sectionTitle)
                        Spacer()
                        Text(units.dims(piece.w, piece.d, piece.h)).foregroundStyle(Color.textSecondary)
                    }
                    if piece.brand != nil { Text(piece.style).foregroundStyle(Color.textSecondary) }
                    if piece.source == .catalogue {
                        Label(fits ? "Fits in this room" : "Doesn’t fit anywhere in the room right now",
                              systemImage: fits ? "checkmark" : "exclamationmark.triangle")
                            .font(.detailStrong)
                            .foregroundStyle(fits ? Color.keep : Color.letGo)
                    }
                    if let credit = piece.credit, let url = credit.sourceURL {
                        Link(destination: url) {
                            Label(credit.source == "Amazon Berkeley Objects" ? "See product photos on Amazon" : "See it on \(credit.source)",
                                  systemImage: "arrow.up.right.square")
                        }
                        .font(.detailStrong)
                        .frame(minHeight: Size.tapTarget)
                    }
                    if canPlace {
                        Button { onPlace() } label: { Label("Add to the layout", systemImage: "plus") }
                            .buttonStyle(.app)
                    }
                    if !DeviceCapabilities.isSimulator {
                        Button(action: onViewInRoom) { Label("View in AR", systemImage: "arkit") }
                            .buttonStyle(.app(canPlace ? .neutral : .primary))
                            .accessibilityHint("Opens the camera and shows the \(piece.name.lowercased()) at its real size")
                    }
                    if let credit = piece.credit {
                        Button { showCredits = true } label: {
                            Text("3D model: \(credit.source), \(credit.license)")
                                .font(.detail)
                                .foregroundStyle(Color.textSecondary)
                                .underline()
                        }
                        .buttonStyle(.plain)
                        .frame(minHeight: Size.tapTarget)
                        .accessibilityHint("Shows the furniture credits")
                    }
                }
                .padding(Space.page)
            }
            .appSheet()
            .appNavigation(piece.name)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
        .sheet(isPresented: $showCredits) { FurnitureCreditsView() }
        .task(id: mode) {
            guard mode == .threeD, scene == nil, let file = piece.model, let url = FurnitureCatalog.modelURL(file) else { return }
            let loaded = try? SCNScene(url: url, options: [.checkConsistency: false])
            loaded?.background.contents = UIColor(red: 0.95, green: 0.94, blue: 0.92, alpha: 1)
            scene = loaded
        }
    }
}

/// "Custom piece": a thing you already own or plan to buy, by its size.
private struct CustomPieceSheet: View {
    let units: UnitSystem
    var onSave: (String, Double, Double, Double) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var w = 100.0
    @State private var d = 50.0
    @State private var h = 75.0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    Text("A piece you already own or plan to buy.").foregroundStyle(Color.textSecondary)
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel("Name")
                        TextField("Grandma’s dresser", text: $name, prompt: Text("Grandma’s dresser").foregroundStyle(Color.textSecondary)).textFieldStyle(.app)
                    }
                    DimensionFields(units: units, w: $w, d: $d, h: $h)
                    Button("Place in plan") {
                        onSave(name.trimmed, w, d, h)
                        dismiss()
                    }
                    .buttonStyle(.app)
                    .disabled(w < 5 || d < 5)
                }
                .padding(Space.page)
            }
            .appSheet()
            .appNavigation("Custom piece")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.large])
    }
}

// MARK: - Preview and reaction

/// "Preview plan": the plan, what's in it and roughly what it costs, then share it.
private struct PlanPreviewSheet: View {
    let room: Room
    let design: Design
    let items: [Item]
    let designs: [Design]
    @Environment(\.dismiss) private var dismiss
    @Environment(SyncEngine.self) private var sync
    @Environment(RoomSession.self) private var session
    @Environment(Router.self) private var router

    var body: some View {
        let resolved = DesignResolver.resolve(items: items, design: design, room: room)
        let units = room.unitSystem
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    Text("\(room.futureUse.isEmpty ? "Proposed layout" : room.futureUse), \(resolved.pieces.count) piece\(resolved.pieces.count == 1 ? "" : "s")")
                        .foregroundStyle(Color.textSecondary)
                    FloorPlanView(room: room, entries: resolved.entries)
                        .card(padding: Space.m, radius: Radius.cardLarge)
                    VStack(spacing: Space.xs) {
                        ForEach(resolved.pieces, id: \.placement.id) { entry in
                            HStack {
                                Text(entry.piece.name)
                                Spacer()
                                Text(units.dims(entry.piece.w, entry.piece.d, entry.piece.h)).foregroundStyle(Color.textSecondary)
                            }
                            .padding(.vertical, Space.m)
                            .accessibilityElement(children: .combine)
                            Hairline()
                        }
                    }
                    if room.hasGuest {
                        Button {
                            let shared = DesignActions.share(design, room: room, existing: designs, sync: sync)
                            session.planDesignPicked = true
                            session.planDesignId = shared.id
                            sync.activity = ActivityEvent(text: "Shared with \(room.name(of: .guest))", symbol: "paperplane", status: nil)
                            dismiss()
                        } label: { Label("Share plan with \(room.name(of: .guest))", systemImage: "paperplane") }
                            .buttonStyle(.app(.primary))
                        Text("\(room.name(of: .guest)) sees this version and can react to it.")
                            .textRole(.hint).frame(maxWidth: .infinity)
                    } else {
                        Button {
                            dismiss()
                            router.roomTab = .people
                        } label: { Label("Invite someone to see it", systemImage: "person.2") }
                            .buttonStyle(.app(.neutral))
                    }
                }
                .padding(Space.page)
            }
            .appSheet()
            .appNavigation(design.name)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

private struct ReactNoteSheet: View {
    let hostName: String
    let initial: String
    var onSend: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Space.l) {
                Text("\(hostName) will see this with the plan.").foregroundStyle(Color.textSecondary)
                TextField("For example: can the bookshelf stay by the window?", text: $text, prompt: Text("For example: can the bookshelf stay by the window?").foregroundStyle(Color.textSecondary), axis: .vertical)
                    .lineLimit(3...8)
                    .textFieldStyle(.appArea)
                Button("Send") { onSend(text.trimmed); dismiss() }
                    .buttonStyle(.app)
                    .disabled(text.trimmed.isEmpty)
            }
            .padding(Space.page)
            .fittedSheet(extra: sheetNavBarHeight)
            .appNavigation("One thing")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear { text = initial }
        }
    }
}

// MARK: - Layout controls

/// A two-sided switch that sits on the picture it changes ("Plan | 3D"). The selected side is
/// solid sage, as on the Sort tab.
struct PictureSwitch<Value: Hashable>: View {
    let options: [(Value, String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { option in
                let isOn = option.0 == selection
                Button { withAnimation { selection = option.0 } } label: {
                    Text(option.1)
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
        }
        .padding(Space.xs / 2)
        .background(Color.surface, in: Capsule())
        .elevation(.card)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Show")
    }
}

/// "Save": names the layout on screen and keeps it as a version.
private struct SaveVersionSheet: View {
    let suggested: String
    var onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var focused: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            Text("Save this layout").textRole(.screenTitle).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: Space.s) {
                SectionLabel("Name")
                TextField("", text: $name)
                    .textFieldStyle(.app)
                    .submitLabel(.done)
                    .focused($focused)
                    .onSubmit(save)
                    .accessibilityLabel("Name")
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
        .onAppear {
            name = suggested
            focused = true
        }
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        onSave(trimmed)
        dismiss()
    }
}

/// The paper plane: shares the layout on screen with the other person, who can then reply.
private struct SharePlanSheet: View {
    /// The other person's name; nil when nobody else is in the room yet.
    let guest: String?
    let layout: String
    var onShare: () -> Void
    var onInvite: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if let guest {
                Text("Share with \(guest)").textRole(.screenTitle).accessibilityAddTraits(.isHeader)
                Text("\(guest) sees “\(layout)” as it is now and can reply.").textRole(.secondary)
                Button("Share") {
                    onShare()
                    dismiss()
                }
                .buttonStyle(.app(.primary))
            } else {
                Text("Share this layout").textRole(.screenTitle).accessibilityAddTraits(.isHeader)
                Text("Nobody else is in this room yet.").textRole(.secondary)
                Button("Invite someone") {
                    dismiss()
                    onInvite()
                }
                .buttonStyle(.app(.primary))
            }
        }
        .padding(Space.page)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fittedSheet()
    }
}
