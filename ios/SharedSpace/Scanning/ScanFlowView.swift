import ARKit
import AVFoundation
import RoomPlan
import SwiftUI

/// What the scan can and can't do, said plainly. RoomPlan finds walls, doors, windows and large
/// furniture; it doesn't see small things or know what anything is worth.
enum ScanCopy {
    /// Shown before a scan starts (on the "Scan with LiDAR" tiles) and while scanning.
    static let before = "We’ll detect large furniture like beds, desks and shelves. Small objects, and objects we don’t recognize, won’t appear. You can add them by hand."

    /// Shown above the list of what the scan found.
    static func found(_ count: Int) -> String {
        switch count {
        case 0: "We didn’t find any furniture. Add what’s in the room by hand."
        case 1: "We found 1 object. Tap it to see its photo, rename it or remove it."
        default: "We found \(count) objects. The numbers on the plan match the list. Tap one to see its photo, rename it or remove it."
        }
    }
}

/// Scan a room with LiDAR (RoomPlan): walk around, tap Done, check what was found, use it.
/// Hands back the walls, doors, windows, ceiling height and furniture in room coordinates.
struct ScanFlowView: View {
    /// "Mine / Sam's / Shared" for a room that holds two people's things (setup only).
    var ownerChoices: [(owner: Owner, title: String)] = []
    /// Where checking the scan sits in the setup's progress bar (setup only).
    var progress: (count: Int, current: Int)? = nil
    /// With the camera off: "Enter the size by hand". Runs once this screen has closed.
    var onEnterByHand: (() -> Void)? = nil
    var onUse: (ScanResult, CapturedRoom) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var camera = CameraAccess.status
    @State private var phase: Phase = .scanning
    @State private var stopRequest = 0
    /// The (i) on the scanning card: what gets detected and what doesn't.
    @State private var showInfo = false

    private enum Phase {
        case scanning, processing
        case review(ScanResult, CapturedRoom)
        case failed(String)
    }

    var body: some View {
        NavigationStack {
            access
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.hidden, for: .navigationBar)
        }
        // Back from Settings with the camera turned on.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            camera = CameraAccess.status
        }
    }

    /// The scan needs the camera: ask the first time, and explain (with a way on) when it's off.
    @ViewBuilder private var access: some View {
        switch camera {
        case .authorized:
            content
        case .notDetermined:
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .task {
                    let granted = await AVCaptureDevice.requestAccess(for: .video)
                    camera = granted ? .authorized : .denied
                }
        default:
            CameraDeniedView(alternative: onEnterByHand.map { enterByHand in
                AddSheetRow(title: "Enter the size by hand", symbol: "ruler") {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { enterByHand() }
                }
            })
            .navigationTitle("Scan the room")
        }
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .scanning, .processing:
            ZStack(alignment: .bottom) {
                RoomCaptureRepresentable(stopRequest: stopRequest) { result in
                    switch result {
                    case .success(let capture):
                        let room = capture.room
                        if var converted = ScanImporter.convert(room) {
                            converted.worldMap = capture.worldMap
                            for i in converted.objects.indices {
                                converted.objects[i].photo = capture.photos[converted.objects[i].id]
                            }
                            phase = .review(converted, room)
                        }
                        else { phase = .failed("We couldn’t find enough walls. Try scanning again, slowly, along every wall.") }
                    case .failure(let error):
                        phase = .failed(error.localizedDescription)
                    }
                }
                .ignoresSafeArea()
                VStack(spacing: Space.s) {
                    if case .processing = phase {
                        ProgressView("Putting the room together…").tint(.accent).foregroundStyle(Color.textPrimary)
                    } else {
                        HStack(alignment: .top, spacing: Space.xs) {
                            Text("Walk slowly and point at every wall, door and window.")
                                .textRole(.body)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button { showInfo.toggle() } label: {
                                Image(systemName: showInfo ? "info.circle.fill" : "info.circle")
                                    .font(.button)
                                    .foregroundStyle(Color.accent)
                                    .frame(width: Size.tapTarget, height: Size.tapTarget)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("What the scan finds")
                        }
                        if showInfo {
                            Text(ScanCopy.before)
                                .textRole(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Button("Done scanning") { phase = .processing; stopRequest += 1 }
                            .buttonStyle(.app(.primary))
                    }
                }
                .padding(Space.l)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.cardLarge, style: .continuous))
                .elevation(.floating)
                .padding(Space.page)
            }
            .navigationTitle("Scan the room")
        case .review(let result, let room):
            ScanReview(result: result, ownerChoices: ownerChoices, progress: progress) { edited in
                onUse(edited, room)
                dismiss()
            } onRescan: {
                phase = .scanning
            }
            .navigationTitle("")
        case .failed(let message):
            ContentUnavailableView {
                Label("The scan didn’t work", systemImage: "viewfinder")
            } description: {
                Text(message)
            } actions: {
                Button("Scan again") { phase = .scanning }.buttonStyle(.app(.primary, width: .hug))
            }
            .navigationTitle("Scan the room")
        }
    }
}

// MARK: - Check the scan

/// What the scan found, before it's used, in two steps like the rest of setup: the room (its
/// outline, doors, closets and windows), then the objects in it.
private struct ScanReview: View {
    @State private var result: ScanResult
    /// "Mine / Sam's / Shared" when the room holds two people's things; empty otherwise.
    let ownerChoices: [(owner: Owner, title: String)]
    /// Where these two steps sit in the setup's progress bar, when shown from setup.
    let progress: (count: Int, current: Int)?
    var onUse: (ScanResult) -> Void
    var onRescan: () -> Void

    private enum Stage { case room, objects }
    @State private var stage: Stage = .room

    @State private var editing: Editing?
    @State private var selectedOpening: UUID?
    @State private var showOpening = false
    @State private var showEditor = false
    @State private var showAdd = false
    @State private var newPhoto: NewPhoto?
    /// Objects left out: everything the scan found starts ticked.
    @State private var unticked: Set<UUID> = []
    @State private var owners: [UUID: Owner] = [:]
    @State private var tab: Owner
    /// "Add photo" for an object the scan didn't photograph.
    @State private var photoTarget: UUID?
    @State private var choosingPhoto = false

    private enum Editing: Identifiable {
        case found(UUID), added(UUID)
        var id: String {
            switch self {
            case .found(let id): "f\(id)"
            case .added(let id): "a\(id)"
            }
        }
    }

    private struct NewPhoto: Identifiable {
        let id = UUID()
        let image: UIImage
    }

    init(result: ScanResult, ownerChoices: [(owner: Owner, title: String)], progress: (count: Int, current: Int)?,
         onUse: @escaping (ScanResult) -> Void, onRescan: @escaping () -> Void) {
        _result = State(initialValue: result)
        _tab = State(initialValue: ownerChoices.first?.owner ?? .host)
        self.ownerChoices = ownerChoices
        self.progress = progress
        self.onUse = onUse
        self.onRescan = onRescan
    }

    private let units = UnitSystem.feet
    private var hasOwners: Bool { ownerChoices.count > 1 }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                if let progress {
                    ProgressSegments(count: progress.count, current: progress.current + (stage == .objects ? 1 : 0))
                }
                switch stage {
                case .room: roomStage
                case .objects: objectsStage
                }
            }
            .pagePadding()
        }
        .pageBackground()
        .safeAreaInset(edge: .bottom) { footer }
        .sheet(isPresented: $showOpening, onDismiss: { selectedOpening = nil }) { openingSheet }
        .sheet(isPresented: $showEditor) { editorSheet }
        .sheet(item: $editing) { target in editSheet(target) }
        .sheet(item: $newPhoto) { photo in
            ScanAddSheet(picture: photo.image) { name in
                result.added.append(.init(name: name, category: ItemCategory.guess(from: name), photo: photo.image))
            }
        }
        .addSheet("Add an object", isPresented: $showAdd, extras: [], asksConsent: false) { image in
            newPhoto = NewPhoto(image: image)
        }
        .itemPhotoPicker(isPresented: $choosingPhoto, asksConsent: false) { image in
            if let id = photoTarget {
                if let i = result.objects.firstIndex(where: { $0.id == id }) { result.objects[i].photo = image }
                if let i = result.added.firstIndex(where: { $0.id == id }) { result.added[i].photo = image }
            }
            photoTarget = nil
        }
    }

    private func heading(_ title: String, _ line: String) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(title).textRole(.screenTitle).accessibilityAddTraits(.isHeader)
            Text(line).textRole(.secondary)
        }
    }

    /// "Scan again" and "Back" sit where "Save as draft" does on other steps; the main button
    /// names the step it leads to.
    private var footer: some View {
        VStack(spacing: Space.m) {
            switch stage {
            case .room:
                Button("Scan again", action: onRescan).buttonStyle(.app(.neutral))
                Button("Next: Check the objects") { stage = .objects }.buttonStyle(.app(.primary))
            case .objects:
                Button("Back to the room") { stage = .room }.buttonStyle(.app(.neutral))
                Button("Next: Review") { onUse(finished) }.buttonStyle(.app(.primary))
            }
        }
        .padding(.horizontal, Space.page)
        .padding(.vertical, Space.m)
        .barBackground()
    }

    /// The scan with the unticked objects left out and, in a shared room, whose each one is.
    private var finished: ScanResult {
        var final = result
        final.objects = result.objects.filter { !unticked.contains($0.id) }.map { o in
            var o = o
            if hasOwners { o.owner = owner(of: o.id) }
            return o
        }
        final.added = result.added.filter { !unticked.contains($0.id) }.map { a in
            var a = a
            if hasOwners { a.owner = owner(of: a.id) }
            return a
        }
        return final
    }

    // MARK: The room

    @ViewBuilder private var roomStage: some View {
        heading("Check the room",
                "\(units.roomLength(result.shape.bounds.maxX)) × \(units.roomLength(result.shape.bounds.maxZ)), ceiling \(units.roomLength(result.heightCm))")
        ScanPlanDrawing(result: result, selectedOpening: selectedOpening)
            .padding(Space.m)
            .card()
        // The same editor as drawing by hand, starting from what the scan found.
        Button { showEditor = true } label: {
            HStack(spacing: Space.m) {
                Text("Edit the room").textRole(.bodyStrong)
                Spacer()
                RowChevron()
            }
            .padding(.horizontal, Space.l)
            .frame(minHeight: Size.row)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listGroup()

        if !result.shape.openings.isEmpty {
            VStack(alignment: .leading, spacing: Space.s) {
                Text("Doors, closets and windows").textRole(.label)
                    .accessibilityAddTraits(.isHeader)
                VStack(spacing: 0) {
                    ForEach(Array(result.shape.openings.enumerated()), id: \.element.id) { i, o in
                        if i > 0 { Hairline(inset: Space.l) }
                        Button {
                            selectedOpening = o.id
                            showOpening = true
                        } label: {
                            HStack(spacing: Space.m) {
                                IconCircle(symbol: symbol(o.kind))
                                VStack(alignment: .leading, spacing: Space.xs) {
                                    Text(o.kind.label).textRole(.bodyStrong)
                                    Text("\(units.roomLength(o.width)) wide, wall \(o.edge + 1)").textRole(.secondary)
                                }
                                Spacer()
                                RowChevron()
                            }
                            .padding(.horizontal, Space.l)
                            .padding(.vertical, Space.m)
                            .frame(minHeight: Size.row)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Shows it on the plan. You can say what it really is, or remove it.")
                    }
                }
                .listGroup()
            }
        }
    }

    /// "What is it?": the scan can mistake a closet for a door.
    private var openingSheet: some View {
        let index = result.shape.openings.firstIndex { $0.id == selectedOpening }
        return VStack(alignment: .leading, spacing: Space.l) {
            Text("What is it?").textRole(.screenTitle).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(Array(RoomShape.Opening.Kind.allCases.enumerated()), id: \.element) { n, kind in
                    if n > 0 { Hairline() }
                    Button {
                        if let index { result.shape.openings[index].kind = kind }
                        showOpening = false
                    } label: {
                        HStack(spacing: Space.m) {
                            Text(kind.label).textRole(.bodyStrong)
                            Spacer()
                            if let index, result.shape.openings[index].kind == kind {
                                Image(systemName: "checkmark").font(.button).foregroundStyle(Color.accent).accessibilityHidden(true)
                            }
                        }
                        .frame(minHeight: Size.row)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Button(role: .destructive) {
                if let index { result.shape.openings.remove(at: index) }
                showOpening = false
            } label: {
                HStack(spacing: Space.m) {
                    Image(systemName: "trash").accessibilityHidden(true)
                    Text("Remove it")
                }
                .font(.bodyText)
                .foregroundStyle(Color.danger)
                .frame(maxWidth: .infinity, minHeight: Size.tapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(Space.page)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fittedSheet()
    }

    private var editorSheet: some View {
        NavigationStack {
            ScrollView {
                ShapeEditor(shape: $result.shape, units: units, showsSummary: false, ceiling: $result.heightCm)
                    .pagePadding()
            }
            .appSheet()
            .appNavigation("Edit the room")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showEditor = false } } }
        }
    }

    private func symbol(_ kind: RoomShape.Opening.Kind) -> String {
        switch kind {
        case .door: "door.left.hand.open"
        case .closet: "cabinet"
        case .window: "window.vertical.closed"
        }
    }

    // MARK: The objects

    private var allIds: [UUID] { result.objects.map(\.id) + result.added.map(\.id) }

    private func owner(of id: UUID) -> Owner { owners[id] ?? ownerChoices.first?.owner ?? .host }

    /// Ticked for another owner: a tap moves it to the tab on screen. Otherwise a tap ticks or unticks.
    private func toggle(_ id: UUID) {
        if hasOwners, !unticked.contains(id), owner(of: id) != tab {
            owners[id] = tab
        } else if unticked.contains(id) {
            unticked.remove(id)
            if hasOwners { owners[id] = tab }
        } else {
            unticked.insert(id)
        }
    }

    @ViewBuilder private var objectsStage: some View {
        heading("Check the objects", "Uncheck anything that isn’t there. You can add photos later to find more.")
        if !result.objects.isEmpty {
            ScanPlanDrawing(result: result) { id in
                if let id { editing = .found(id) }
            }
            .padding(Space.m)
            .card()
        }
        HStack(spacing: Space.m) {
            Text("\(allIds.count) \(allIds.count == 1 ? "object" : "objects")").textRole(.label).accessibilityAddTraits(.isHeader)
            Spacer()
            Button { showAdd = true } label: { Label("Add", systemImage: "plus") }
                .font(.buttonCompact)
                .foregroundStyle(Color.accent)
                .frame(minHeight: Size.tapTarget)
                .buttonStyle(.plain)
                .accessibilityLabel("Add an object")
        }
        if hasOwners {
            VStack(alignment: .leading, spacing: Space.s) {
                SectionLabel("Select the ones that are")
                HStack(spacing: Space.s) {
                    ForEach(ownerChoices, id: \.owner) { choice in
                        let count = allIds.filter { !unticked.contains($0) && owner(of: $0) == choice.owner }.count
                        Button { tab = choice.owner } label: {
                            HStack(spacing: Space.xs) {
                                Text(choice.title).lineLimit(1).minimumScaleFactor(0.75)
                                if count > 0 { Text("\(count)").opacity(0.75) }
                            }
                            .padding(.horizontal, -Space.s)
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(AppChipStyle(isSelected: tab == choice.owner))
                        .accessibilityAddTraits(tab == choice.owner ? [.isSelected] : [])
                    }
                }
            }
        }
        if !allIds.isEmpty {
            VStack(spacing: 0) {
                ForEach(Array(result.objects.enumerated()), id: \.element.id) { i, o in
                    if i > 0 { Hairline(inset: Space.l) }
                    objectRow(id: o.id, number: i + 1, name: o.name, detail: units.dims(o.w, o.d, o.h),
                              photo: o.photo, category: o.category) { editing = .found(o.id) }
                }
                ForEach(Array(result.added.enumerated()), id: \.element.id) { i, a in
                    if i > 0 || !result.objects.isEmpty { Hairline(inset: Space.l) }
                    objectRow(id: a.id, number: result.objects.count + i + 1, name: a.name,
                              detail: a.photo == nil ? "Added by you" : "Added from a photo",
                              photo: a.photo, category: a.category) { editing = .added(a.id) }
                }
            }
            .listGroup()
        }
    }

    /// Number (a tick once kept) · picture · name. The tick keeps or leaves out; the chevron edits.
    private func objectRow(id: UUID, number: Int, name: String, detail: String, photo: UIImage?,
                           category: ItemCategory, onEdit: @escaping () -> Void) -> some View {
        let on = !unticked.contains(id)
        let elsewhere = hasOwners && on && owner(of: id) != tab
        return HStack(spacing: Space.m) {
            Button { toggle(id) } label: {
                Group {
                    if on { TickBadge(isOn: true) } else { NumberBadge(number: number, size: Size.tick) }
                }
                .frame(minWidth: Size.tapTarget, minHeight: Size.tapTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(on ? "Leave out \(name)" : "Keep \(name)")
            Button(action: onEdit) {
                HStack(spacing: Space.m) {
                    Group {
                        if let photo {
                            Image(uiImage: photo).resizable().scaledToFill()
                        } else {
                            CategoryGlyph(category: category, side: Size.thumbnail)
                        }
                    }
                    .frame(width: Size.thumbnail, height: Size.thumbnail)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(name).textRole(.bodyStrong).multilineTextAlignment(.leading)
                        Text(detail).textRole(.secondary)
                    }
                    Spacer(minLength: Space.s)
                    if elsewhere, let title = ownerChoices.first(where: { $0.owner == owner(of: id) })?.title {
                        AppTag(kind: .neutral, text: title)
                    }
                    RowChevron()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows its photo. You can rename it or remove it.")
            // No photo from the scan: a small "Add photo" button on the icon, outside the row's button.
            .overlay(alignment: .leading) {
                if photo == nil {
                    Color.clear
                        .frame(width: Size.thumbnail, height: Size.thumbnail)
                        .addPhotoBadge(true, name: name) { photoTarget = id; choosingPhoto = true }
                }
            }
        }
        .padding(.leading, Space.s)
        .padding(.trailing, Space.l)
        .padding(.vertical, Space.s)
        .frame(minHeight: Size.row)
        .opacity(on && !elsewhere ? 1 : 0.5)
    }

    @ViewBuilder private func editSheet(_ target: Editing) -> some View {
        switch target {
        case .found(let id):
            if let i = result.objects.firstIndex(where: { $0.id == id }) {
                ScanThingSheet(title: "Object \(i + 1)", name: result.objects[i].name, category: result.objects[i].category,
                               photo: result.objects[i].photo, plan: AnyView(ScanPlanDrawing(result: result, highlighted: id))) { edit in
                    if let edit {
                        result.objects[i].name = edit.name
                        result.objects[i].category = edit.category
                    } else {
                        result.objects.remove(at: i)
                    }
                }
            }
        case .added(let id):
            if let i = result.added.firstIndex(where: { $0.id == id }) {
                ScanThingSheet(title: "Edit object", name: result.added[i].name, category: result.added[i].category,
                               photo: result.added[i].photo, plan: nil) { edit in
                    if let edit { result.added[i].name = edit.name; result.added[i].category = edit.category }
                    else { result.added.remove(at: i) }
                }
            }
        }
    }
}

/// An object added from a photo of it: the picture, a name the app suggests, and Add.
private struct ScanAddSheet: View {
    let picture: UIImage
    var onAdd: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var focused: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xl) {
            Text("Add an object").textRole(.screenTitle).accessibilityAddTraits(.isHeader)
            HStack(alignment: .bottom, spacing: Space.l) {
                Image(uiImage: picture).resizable().scaledToFill()
                    .frame(width: Size.thumbnailLarge + Space.m, height: Size.thumbnailLarge + Space.m)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.s) {
                    SectionLabel("Name")
                    TextField("", text: $name)
                        .textFieldStyle(.app)
                        .submitLabel(.done)
                        .focused($focused)
                        .onSubmit(add)
                        .accessibilityLabel("Name")
                }
            }
            Button("Add", action: add)
                .buttonStyle(.app(.primary))
                .disabled(trimmed.isEmpty)
            Spacer(minLength: 0)
        }
        .padding(Space.page)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appSheet()
        // Tall enough that the keyboard doesn't cover Add.
        .presentationDetents([.fraction(0.75)])
        .task {
            // The photo suggests a name; it stays editable.
            if let found = try? await PhotoDetector.detect(in: picture),
               let best = found.filter({ !$0.name.isEmpty }).max(by: { $0.box.width * $0.box.height < $1.box.width * $1.box.height }),
               trimmed.isEmpty {
                name = best.name
            }
            focused = true
        }
    }

    private func add() {
        guard !trimmed.isEmpty else { return }
        onAdd(trimmed)
        dismiss()
    }
}

/// The scanned floor plan: things numbered like the list, one highlighted, one opening ringed.
private struct ScanPlanDrawing: View {
    let result: ScanResult
    var highlighted: UUID?
    var selectedOpening: UUID?
    /// Tap a thing on the plan.
    var onTap: ((UUID?) -> Void)?

    var body: some View {
        let b = result.shape.bounds
        GeometryReader { geo in
            let t = PlanTransform(fitting: geo.size, width: b.maxX, length: b.maxZ)
            Canvas { c, _ in
                ShapeDrawing.drawFloor(result.shape, t, fill: .surface, in: &c)
                for o in result.objects {
                    let r = t.rect(RoomGeometry.footprint(x: o.x, z: o.z, w: o.w, d: o.d, yawDeg: o.yawDeg))
                    let on = o.id == highlighted
                    let path = Path(roundedRect: r, cornerRadius: Radius.drawing)
                    c.fill(path, with: .color(on ? .tintSage : .surfaceMuted))
                    c.stroke(path, with: .color(on ? .accent : .outlineStrong), lineWidth: on ? Stroke.heavy : Stroke.regular)
                }
                ShapeDrawing.drawWalls(result.shape, t, in: &c)
                ShapeDrawing.drawOpenings(result.shape, t, in: &c)
                if let id = selectedOpening, let o = result.shape.openings.first(where: { $0.id == id }),
                   let p = result.shape.placement(of: o) {
                    let center = t.point(p.center.x, p.center.z)
                    let r = max(p.width * t.scale / 2 + 6, Size.tick / 2)
                    c.stroke(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)),
                             with: .color(.accent), lineWidth: Stroke.heavy)
                }
                // Numbers last, so they're never under a wall or another thing.
                for (i, o) in result.objects.enumerated() {
                    let p = t.point(o.x, o.z)
                    let r = Size.tick / 2
                    let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
                    c.fill(dot, with: .color(o.id == highlighted ? .accent : .surface))
                    c.stroke(dot, with: .color(.accent), lineWidth: Stroke.bold)
                    c.draw(Text("\(i + 1)").font(.badge).foregroundStyle(o.id == highlighted ? Color.onAccent : Color.textPrimary), at: p)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { location in
                guard let onTap else { return }
                let p = t.cm(location)
                let hit = result.objects.min { hypot($0.x - p.x, $0.z - p.z) < hypot($1.x - p.x, $1.z - p.z) }
                if let hit {
                    let f = RoomGeometry.footprint(x: hit.x, z: hit.z, w: hit.w, d: hit.d, yawDeg: hit.yawDeg)
                    let pad = Size.tapTarget / 2 / max(t.scale, 0.01)
                    if p.x >= f.x - pad, p.x <= f.maxX + pad, p.z >= f.z - pad, p.z <= f.maxZ + pad { onTap(hit.id); return }
                }
                onTap(nil)
            }
        }
        .aspectRatio(max(b.maxX, 1) / max(b.maxZ, 1), contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Scanned floor plan with \(result.objects.count) objects: "
                            + result.objects.enumerated().map { "\($0.offset + 1), \($0.element.name)" }.joined(separator: "; "))
    }
}

/// One thing from the scan: its photo, where it is, its name and kind. Remove it if it isn't furniture.
private struct ScanThingSheet: View {
    let title: String
    @State var name: String
    @State var category: ItemCategory
    let photo: UIImage?
    let plan: AnyView?
    var isNew = false
    /// nil = remove.
    var onDone: ((name: String, category: ItemCategory)?) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    if let photo {
                        Image(uiImage: photo).resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 280)
                            .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                            .accessibilityLabel("Photo of this object from the scan")
                    } else if !isNew && plan != nil {
                        Text("The camera didn’t get a clear look at this one. Use the plan below to find it.")
                            .textRole(.secondary)
                    }
                    if let plan {
                        VStack(alignment: .leading, spacing: Space.s) {
                            SectionLabel("Where it is")
                            plan
                                .frame(maxHeight: 220)
                                .frame(maxWidth: .infinity)
                                .padding(Space.s)
                                .card()
                        }
                    }
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel("Name")
                        TextField("Desk", text: $name, prompt: Text("Desk").foregroundStyle(Color.textSecondary))
                            .textFieldStyle(.app).submitLabel(.done)
                            .onChange(of: name) { old, new in
                                // While the name still matches the kind, follow the kind.
                                if isNew { let guess = ItemCategory.guess(from: new); if guess != .other { category = guess } }
                            }
                    }
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel("What is it?")
                        FlowLayout(spacing: Space.s) {
                            ForEach(ItemCategory.addable) { kind in
                                AppChip(title: kind.label, symbol: kind.symbol, isSelected: category == kind) {
                                    // Renaming along with the kind, unless it was given its own name.
                                    if name.trimmed.isEmpty || name == category.label { name = kind.label }
                                    category = kind
                                }
                            }
                        }
                    }
                    Button(isNew ? "Add it" : "Save") {
                        onDone((name.trimmed, category))
                        dismiss()
                    }
                    .buttonStyle(.app)
                    .disabled(name.trimmed.isEmpty)
                    if !isNew {
                        Button("Remove, it isn’t furniture", role: .destructive) { onDone(nil); dismiss() }
                            .buttonStyle(.app(.destructive, size: .compact))
                    }
                }
                .padding(Space.page)
            }
            .appSheet()
            .appNavigation(title)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.large])
    }
}

// MARK: - Scanning

/// Apple's RoomCaptureView: live scanning with its own coaching. While it runs, a few camera
/// frames are kept so each thing found can get its own picture.
private struct RoomCaptureRepresentable: UIViewRepresentable {
    let stopRequest: Int
    var onFinish: (Result<ScanCapture, Error>) -> Void

    struct ScanCapture {
        let room: CapturedRoom
        let worldMap: ARWorldMap?
        /// A picture of each thing found, by RoomPlan identifier.
        var photos: [UUID: UIImage] = [:]
    }

    func makeUIView(context: Context) -> RoomCaptureView {
        let view = RoomCaptureView(frame: .zero)
        view.delegate = context.coordinator
        view.captureSession.run(configuration: RoomCaptureSession.Configuration())
        context.coordinator.startSnapshots(view.captureSession.arSession)
        return view
    }

    func updateUIView(_ view: RoomCaptureView, context: Context) {
        context.coordinator.onFinish = onFinish
        if stopRequest != context.coordinator.stopRequest {
            context.coordinator.stopRequest = stopRequest
            context.coordinator.stopSnapshots()
            // Keep ARKit's map of the room (on this phone only) so AR can line up with it later,
            // then finish the scan. A map that isn't ready is simply skipped.
            let coordinator = context.coordinator
            view.captureSession.arSession.getCurrentWorldMap { map, _ in
                DispatchQueue.main.async {
                    coordinator.worldMap = map
                    view.captureSession.stop()
                }
            }
        }
    }

    static func dismantleUIView(_ view: RoomCaptureView, coordinator: Coordinator) {
        coordinator.stopSnapshots()
        view.captureSession.stop()
    }

    func makeCoordinator() -> Coordinator {
        // "Scan again" makes a new scanner: it starts from the current stop count, so it doesn't stop at once.
        let coordinator = Coordinator(onFinish: onFinish)
        coordinator.stopRequest = stopRequest
        return coordinator
    }

    @objc(SSRoomCaptureCoordinator)
    final class Coordinator: NSObject, RoomCaptureViewDelegate {
        var onFinish: (Result<ScanCapture, Error>) -> Void
        var stopRequest = 0
        var worldMap: ARWorldMap?
        let snapshots = ScanSnapshots()
        var timer: Timer?

        init(onFinish: @escaping (Result<ScanCapture, Error>) -> Void) { self.onFinish = onFinish }

        // RoomCaptureViewDelegate requires NSCoding; the coordinator is never archived.
        required init?(coder: NSCoder) { nil }
        func encode(with coder: NSCoder) {}

        func startSnapshots(_ session: ARSession) {
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self, weak session] _ in
                guard let self, let frame = session?.currentFrame else { return }
                self.snapshots.offer(frame)
            }
        }

        func stopSnapshots() {
            timer?.invalidate()
            timer = nil
        }

        func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: (any Error)?) -> Bool { true }

        func captureView(didPresent processedResult: CapturedRoom, error: (any Error)?) {
            let finish = onFinish
            if let error {
                DispatchQueue.main.async { finish(.failure(error)) }
                return
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                let photos = await self.snapshots.pictures(for: processedResult.objects)
                self.snapshots.clear()
                finish(.success(ScanCapture(room: processedResult, worldMap: self.worldMap, photos: photos)))
            }
        }
    }
}
