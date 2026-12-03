import ARKit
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
    var onUse: (ScanResult, CapturedRoom) -> Void
    @Environment(\.dismiss) private var dismiss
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
            content
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.hidden, for: .navigationBar)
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
            ScanReview(result: result) { edited in
                onUse(edited, room)
                dismiss()
            } onRescan: {
                phase = .scanning
            }
            .navigationTitle("Check the scan")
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

/// What the scan found, before it's used. Everything can be fixed here: rename a thing or change
/// what kind it is, remove what isn't furniture, add what was missed, and say whether each door
/// is really a door, a closet or a window.
private struct ScanReview: View {
    @State private var result: ScanResult
    var onUse: (ScanResult) -> Void
    var onRescan: () -> Void

    @State private var editing: Editing?
    @State private var highlighted: UUID?
    @State private var selectedOpening: UUID?

    private enum Editing: Identifiable {
        case found(UUID), added(UUID), new
        var id: String {
            switch self {
            case .found(let id): "f\(id)"
            case .added(let id): "a\(id)"
            case .new: "new"
            }
        }
    }

    init(result: ScanResult, onUse: @escaping (ScanResult) -> Void, onRescan: @escaping () -> Void) {
        _result = State(initialValue: result)
        self.onUse = onUse
        self.onRescan = onRescan
    }

    private let units = UnitSystem.feet
    private static let planAnchor = "scan-plan"

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    ScanPlanDrawing(result: result, highlighted: highlighted, selectedOpening: selectedOpening) { id in
                        if let id { editing = .found(id) }
                    }
                    .padding(Space.m)
                    .card()
                    .id(Self.planAnchor)

                    let doors = result.shape.openings.filter { $0.kind == .door }.count
                    let closets = result.shape.openings.filter { $0.kind == .closet }.count
                    let windows = result.shape.openings.filter { $0.kind == .window }.count
                    Text("\(units.roomLength(result.shape.bounds.maxX)) × \(units.roomLength(result.shape.bounds.maxZ)), ceiling \(units.roomLength(result.heightCm)) · \(result.shape.corners.count) walls, \(plural(doors, "door")), \(closets > 0 ? plural(closets, "closet") + ", " : "")\(plural(windows, "window"))")
                        .textRole(.secondary)

                    furniture
                    openings(proxy)

                    Button("Use this scan") { onUse(result) }.buttonStyle(.app(.primary))
                    Button("Scan again", action: onRescan).buttonStyle(.app(.primary, size: .compact)).frame(maxWidth: .infinity)
                }
                .pagePadding()
            }
        }
        .pageBackground()
        .sheet(item: $editing) { target in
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
                    ScanThingSheet(title: "Edit item", name: result.added[i].name, category: result.added[i].category,
                                   photo: nil, plan: nil) { edit in
                        if let edit { result.added[i].name = edit.name; result.added[i].category = edit.category }
                        else { result.added.remove(at: i) }
                    }
                }
            case .new:
                ScanThingSheet(title: "Add something we missed", name: "", category: .other, photo: nil, plan: nil, isNew: true) { edit in
                    if let edit { result.added.append(.init(name: edit.name, category: edit.category)) }
                }
            }
        }
    }

    // MARK: Furniture

    private var furniture: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Furniture").font(.cardTitle).accessibilityAddTraits(.isHeader)
            Text(ScanCopy.found(result.objects.count)).textRole(.body)
            if !result.objects.isEmpty || !result.added.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(result.objects.enumerated()), id: \.element.id) { i, o in
                        Button { highlighted = o.id; editing = .found(o.id) } label: {
                            thingRow(number: i + 1, name: o.name, detail: units.dims(o.w, o.d, o.h),
                                     photo: o.photo, category: o.category)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Shows its photo. You can rename it or remove it.")
                        Hairline(inset: Space.m)
                    }
                    ForEach(result.added) { a in
                        Button { editing = .added(a.id) } label: {
                            thingRow(number: nil, name: a.name, detail: "Added by hand", photo: nil, category: a.category)
                        }
                        .buttonStyle(.plain)
                        Hairline(inset: Space.m)
                    }
                }
                .listGroup()
            }
            Button { editing = .new } label: { Label("Add something we missed", systemImage: "plus") }
                .buttonStyle(.app(.primary, size: .compact))
            Text("Small objects the scan can’t see, like boxes or a guitar, can also be added later from a photo.")
                .textRole(.hint)
        }
    }

    private func thingRow(number: Int?, name: String, detail: String, photo: UIImage?, category: ItemCategory) -> some View {
        HStack(spacing: Space.m) {
            if let number {
                NumberBadge(number: number, size: Size.tick)
            } else {
                Image(systemName: "hand.point.up.left").foregroundStyle(Color.iconNeutral)
                    .frame(width: Size.tick).accessibilityHidden(true)
            }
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
                Text(name).textRole(.bodyStrong)
                Text(detail).textRole(.secondary)
            }
            Spacer()
            RowChevron()
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .frame(minHeight: Size.tapTarget + Space.s)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: Doors, closets and windows

    @ViewBuilder private func openings(_ proxy: ScrollViewProxy) -> some View {
        if !result.shape.openings.isEmpty {
            VStack(alignment: .leading, spacing: Space.m) {
                Text("Doors, closets and windows").font(.cardTitle).accessibilityAddTraits(.isHeader)
                Text("The scan can mistake a closet for a door. Tap one to find it on the plan, then say what it really is, or remove it.")
                    .textRole(.secondary)
                VStack(spacing: 0) {
                    ForEach(Array(result.shape.openings.enumerated()), id: \.element.id) { i, o in
                        VStack(alignment: .leading, spacing: Space.s) {
                            Button {
                                selectedOpening = selectedOpening == o.id ? nil : o.id
                                if selectedOpening != nil { withAnimation { proxy.scrollTo(Self.planAnchor, anchor: .top) } }
                            } label: {
                                HStack(spacing: Space.m) {
                                    Image(systemName: symbol(o.kind))
                                        .foregroundStyle(o.id == selectedOpening ? Color.accent : Color.iconNeutral)
                                        .frame(width: Size.iconColumn)
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: Space.xs) {
                                        Text(o.kind.label).textRole(.bodyStrong)
                                        Text("\(units.roomLength(o.width)) wide · wall \(o.edge + 1)").textRole(.secondary)
                                    }
                                    Spacer()
                                    if o.id == selectedOpening {
                                        Text("Shown on plan").font(.detailStrong).foregroundStyle(Color.accent)
                                    }
                                }
                                .frame(minHeight: Size.tapTarget)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(o.id == selectedOpening ? .isSelected : [])
                            HStack(spacing: Space.s) {
                                FlowLayout(spacing: Space.s) {
                                    ForEach(RoomShape.Opening.Kind.allCases, id: \.self) { kind in
                                        AppChip(title: kind.label, isSelected: o.kind == kind) {
                                            result.shape.openings[i].kind = kind
                                            selectedOpening = o.id
                                        }
                                    }
                                }
                                Spacer()
                                IconButton(symbol: "trash", label: "Remove this \(o.kind.label.lowercased())", role: .destructive) {
                                    result.shape.openings.remove(at: i)
                                    if selectedOpening == o.id { selectedOpening = nil }
                                }
                            }
                        }
                        .padding(.horizontal, Space.m)
                        .padding(.vertical, Space.s)
                        if i < result.shape.openings.count - 1 { Hairline(inset: Space.m) }
                    }
                }
                .listGroup()
            }
        }
    }

    private func symbol(_ kind: RoomShape.Opening.Kind) -> String {
        switch kind {
        case .door: "door.left.hand.open"
        case .closet: "cabinet"
        case .window: "window.vertical.closed"
        }
    }

    private func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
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
