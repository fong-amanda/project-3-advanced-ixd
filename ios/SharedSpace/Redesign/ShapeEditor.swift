import SwiftUI

/// Edit a room's outline by tapping what you want to change, the way floor-plan apps do it:
/// a wall (its length; add a door, closet, window or corner to it), a door or window (what it
/// is, its width), a corner (move or remove it), or the floor (the room's shape and ceiling).
/// One panel shows under the drawing for whatever is selected. Every drag also has buttons.
struct ShapeEditor: View {
    @Binding var shape: RoomShape
    let units: UnitSystem
    /// The "11′ 2″ × 12′ 6″ · 139 sq ft" line. Off where the screen shows the sizes itself.
    var showsSummary = true
    /// Ceiling height, edited in the Room panel when given.
    var ceiling: Binding<Double>? = nil

    @State private var selectedCorner: Int?
    @State private var selectedOpening: UUID?
    @State private var selectedWall: Int?
    @State private var roomSelected = false
    @State private var drag: DragTarget?

    private enum DragTarget { case corner(Int), opening(UUID), wall(Int), room, empty }

    /// The bottom sheets this editor opens: what to add to a wall, what an opening is, typing a length.
    private enum EditorSheet: Identifiable {
        case add(wall: Int), type(UUID), length(LengthEntry), shape
        var id: String {
            switch self {
            case .shape: "shape"
            case .add(let wall): "add-\(wall)"
            case .type(let id): "type-\(id)"
            case .length(let entry): "length-\(entry.id)"
            }
        }
    }
    @State private var sheet: EditorSheet?

    private func clearSelection() {
        selectedCorner = nil
        selectedOpening = nil
        selectedWall = nil
        roomSelected = false
    }

    /// Changes whenever what's selected changes, so the page can follow it.
    private var selectionKey: String {
        "\(selectedCorner ?? -1)|\(selectedWall ?? -1)|\(selectedOpening?.uuidString ?? "")"
    }

    var body: some View {
        // Dragging on the drawing edits the room, so it can't scroll the page. Instead the page
        // moves by itself: down to the panel when something is selected, back up on Done.
        ScrollViewReader { proxy in
            content
                .onChange(of: selectionKey) { _, key in
                    let nothing = key == "-1|-1|"
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(nothing ? "editorTop" : "editorBottom", anchor: nothing ? UnitPoint(x: 0.5, y: 0.2) : .bottom)
                        }
                    }
                }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            // Shape first, above the drawing: one row that opens the shapes in a sheet.
            Button { sheet = .shape } label: {
                HStack(spacing: Space.m) {
                    Text("Shape").textRole(.body)
                    Spacer()
                    Text(shape.matchingPreset()?.label ?? "Custom").textRole(.secondary)
                    RowChevron()
                }
                .frame(minHeight: Size.row)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Space.l)
            .card(padding: 0)
            .id("editorTop")
            canvas
                .aspectRatio(1, contentMode: .fit)
                .card(padding: 0, radius: Radius.cardLarge)
            if shape.selfIntersects {
                NoteBar(text: "Two walls cross. Move a corner so the walls don’t cross.", symbol: "exclamationmark.triangle", tone: .warning)
            }
            // One panel at a time, for whatever is selected on the drawing.
            if let id = selectedOpening, let o = shape.openings.first(where: { $0.id == id }) {
                panel(o.kind.label) { openingControls(o) }
            } else if let i = selectedCorner, i < shape.corners.count {
                panel("Corner") { cornerControls(i) }
            } else if let i = selectedWall, i < shape.corners.count {
                panel("Wall") { wallControls(i) }
            } else {
                // Nothing selected: the space under the drawing stays empty, so a panel showing
                // up there reads as the answer to a tap.
                Text("Tap a wall to resize it or add a door.").textRole(.hint)
                if let ceiling {
                    lengthRow("Ceiling", value: ceiling, range: 200...400)
                        .padding(.horizontal, Space.l)
            .card(padding: 0)
                }
            }
            Color.clear.frame(height: 1).id("editorBottom")
        }
        .sheet(item: $sheet) { which in
            switch which {
            case .add(let wall): addSheet(wall)
            case .type(let id): typeSheet(id)
            case .length(let entry): LengthEntrySheet(entry: entry, units: units)
            case .shape: shapeSheet
            }
        }
    }

    /// The panel under the drawing: what's selected, Done, then its controls.
    private func panel<Content: View>(_ title: String, detail: String? = nil, showsDone: Bool = true,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Space.m) {
            HStack {
                Text(title).textRole(.cardTitle).accessibilityAddTraits(.isHeader)
                Spacer()
                if showsDone {
                    Button("Done") { clearSelection() }
                        .buttonStyle(.app(.primary, size: .compact))
                } else if let detail {
                    Text(detail).textRole(.secondary).monospacedDigit()
                }
            }
            .frame(minHeight: Size.tapTarget)
            .padding(.bottom, Space.s)
            content()
        }
        .card(padding: Space.l)
    }

    // MARK: Panel parts

    /// One setting per row: its name on the left, its control on the right.
    private func row<Control: View>(_ label: String, @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: Space.m) {
            Text(label).textRole(.body)
            Spacer(minLength: Space.m)
            control()
        }
        .frame(minHeight: Size.row)
    }

    /// A length as a row: − [value] +. The value is an outlined box, like a field; tap it to type.
    private func lengthRow(_ label: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        let box = RoundedRectangle(cornerRadius: Radius.thumb, style: .continuous)
        return row(label) {
            HStack(spacing: Space.xs) {
                stepButton("minus", "Less \(label.lowercased())", disabled: value.wrappedValue <= range.lowerBound) {
                    value.wrappedValue = max(range.lowerBound, value.wrappedValue - units.stepCm)
                }
                Button {
                    sheet = .length(LengthEntry(title: label, value: value.wrappedValue, range: range) { value.wrappedValue = $0 })
                } label: {
                    Text(units.roomLength(value.wrappedValue))
                        .font(.bodyStrong).monospacedDigit().foregroundStyle(Color.textPrimary)
                        .padding(.horizontal, Space.s)
                        .frame(minWidth: 84, minHeight: 40)
                        .background(box.fill(Color.surface))
                        .overlay(box.strokeBorder(Color.outlineStrong, lineWidth: Stroke.regular))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label), \(units.roomLength(value.wrappedValue))")
                .accessibilityHint("Type a size")
                stepButton("plus", "More \(label.lowercased())", disabled: value.wrappedValue >= range.upperBound) {
                    value.wrappedValue = min(range.upperBound, value.wrappedValue + units.stepCm)
                }
            }
        }
    }

    /// − and + are smaller than the panel's buttons, so the two don't read as the same thing.
    private func stepButton(_ symbol: String, _ label: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.buttonCompact)
                .frame(width: 32, height: 32)
                .overlay(Circle().strokeBorder(Color.outline, lineWidth: Stroke.regular))
                .frame(width: 40, height: Size.tapTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(disabled ? Color.textSecondary : Color.textPrimary)
        .disabled(disabled)
        .accessibilityLabel(label)
    }

    /// Deleting is the last row of a panel, away from Done.
    private func deleteRow(_ title: String, action: @escaping () -> Void) -> some View {
        Button(role: .destructive, action: action) {
            HStack(spacing: Space.m) {
                Image(systemName: "trash").accessibilityHidden(true)
                Text(title)
                Spacer()
            }
            .font(.bodyText)
            .foregroundStyle(Color.danger)
            .frame(minHeight: Size.tapTarget)
            .padding(.top, Space.m)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Sheets (same build as "Add a photo": a title, then one card of rows)

    private func choiceSheet<Rows: View>(_ title: String, rows: Int, @ViewBuilder content: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text(title).textRole(.screenTitle).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) { content() }
            Spacer(minLength: 0)
        }
        .padding(Space.page)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appSheet()
        .presentationDetents([.height(CGFloat(132 + rows * 82))])
    }

    private func choiceRow(_ glyph: PlanGlyph.Kind, _ title: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.m) {
                PlanGlyph(kind: glyph)
                Text(title).textRole(.bodyStrong)
                Spacer()
                if selected {
                    Image(systemName: "checkmark").font(.button).foregroundStyle(Color.accent).accessibilityHidden(true)
                }
            }
            .padding(.vertical, Space.m)
            .frame(minHeight: Size.row + Space.l)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func addSheet(_ wall: Int) -> some View {
        choiceSheet("Add to this wall", rows: 4) {
            choiceRow(.door, "Door") { sheet = nil; addOpening(.door, onWall: wall) }
            Hairline(inset: Size.iconCircle + Space.m)
            choiceRow(.closet, "Closet") { sheet = nil; addOpening(.closet, onWall: wall) }
            Hairline(inset: Size.iconCircle + Space.m)
            choiceRow(.window, "Window") { sheet = nil; addOpening(.window, onWall: wall) }
            Hairline(inset: Size.iconCircle + Space.m)
            choiceRow(.corner, "Corner") {
                sheet = nil
                guard wall < shape.corners.count else { return }
                let corner = shape.insertCorner(onEdge: wall)
                clearSelection()
                selectedCorner = corner
            }
        }
    }

    private func typeSheet(_ id: UUID) -> some View {
        let current = shape.openings.first { $0.id == id }?.kind
        func set(_ kind: RoomShape.Opening.Kind) {
            sheet = nil
            if let k = shape.openings.firstIndex(where: { $0.id == id }) { shape.openings[k].kind = kind }
        }
        return choiceSheet("Type", rows: 3) {
            choiceRow(.door, "Door", selected: current == .door) { set(.door) }
            Hairline(inset: Size.iconCircle + Space.m)
            choiceRow(.closet, "Closet", selected: current == .closet) { set(.closet) }
            Hairline(inset: Size.iconCircle + Space.m)
            choiceRow(.window, "Window", selected: current == .window) { set(.window) }
        }
    }

    /// Where a wall's length label sits: just outside the wall, at its middle.
    private func labelPoint(_ e: RoomShape.Edge, _ t: PlanTransform) -> CGPoint {
        let mid = e.point(at: 0.5)
        let n = shape.inwardNormal(e)
        return t.point(mid.x - n.x * 24 / t.scale * 1.2, mid.z - n.z * 24 / t.scale * 1.2)
    }

    // MARK: Canvas

    private func transform(_ size: CGSize) -> PlanTransform {
        let b = shape.bounds
        let side = max(b.maxX, b.maxZ, 300) + 160
        let scale = size.width / side
        return PlanTransform(scale: scale, origin: CGPoint(x: (size.width - b.maxX * scale) / 2, y: (size.height - b.maxZ * scale) / 2))
    }

    private var canvas: some View {
        GeometryReader { geo in
            let t = transform(geo.size)
            Canvas { c, size in
                // Grid every metre.
                var grid = Path()
                let step = 100 * t.scale
                var x = t.origin.x.truncatingRemainder(dividingBy: step)
                while x < size.width { grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height)); x += step }
                var y = t.origin.y.truncatingRemainder(dividingBy: step)
                while y < size.height { grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y)); y += step }
                c.stroke(grid, with: .color(.divider), lineWidth: Stroke.hairline)

                ShapeDrawing.drawFloor(shape, t, fill: .tintSage, in: &c)
                c.stroke(ShapeDrawing.outline(shape, t), with: .color(.textPrimary),
                         style: StrokeStyle(lineWidth: Stroke.heavy, lineJoin: .round))

                for e in shape.edges {
                    let on = e.index == selectedWall
                    if on {
                        var wall = Path()
                        wall.move(to: t.point(e.a.x, e.a.z))
                        wall.addLine(to: t.point(e.b.x, e.b.z))
                        c.stroke(wall, with: .color(.accent), style: StrokeStyle(lineWidth: Stroke.heavy * 2, lineCap: .round))
                    }
                    if e.length >= 50 {
                        // The length sits by its wall as a small label you can tap.
                        let label = c.resolve(Text(units.roomLength(e.length)).font(.badge)
                            .foregroundStyle(on ? Color.onAccent : Color.textPrimary))
                        let at = labelPoint(e, t)
                        let s = label.measure(in: CGSize(width: 200, height: 40))
                        let box = CGRect(x: at.x - s.width / 2 - 6, y: at.y - s.height / 2 - 3, width: s.width + 12, height: s.height + 6)
                        let pill = Path(roundedRect: box, cornerRadius: 6)
                        c.fill(pill, with: .color(on ? .accent : .surface))
                        if !on { c.stroke(pill, with: .color(.outline), lineWidth: Stroke.hairline) }
                        c.draw(label, at: at)
                    }
                }
                ShapeDrawing.drawOpenings(shape, t, selected: selectedOpening, handles: true, in: &c)
                for (i, corner) in shape.corners.enumerated() {
                    let p = t.point(corner.x, corner.z)
                    let r = Size.tick / 3
                    let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
                    c.fill(dot, with: .color(i == selectedCorner ? .accent : .surface))
                    c.stroke(dot, with: .color(.accent), lineWidth: Stroke.heavy)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in changed(value, t) }
                .onEnded { value in ended(value, t) })
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Room shape, \(shape.corners.count) corners, \(shape.openings.count) doors, closets and windows")
        .accessibilityChildren {
            Rectangle()
                .accessibilityLabel("Room: shape and ceiling")
                .accessibilityAddTraits(roomSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { clearSelection(); roomSelected = true }
            ForEach(Array(shape.corners.indices), id: \.self) { i in
                Rectangle()
                    .accessibilityLabel("Wall \(i + 1), \(units.roomLength(shape.edges[i].length))")
                    .accessibilityAddTraits(i == selectedWall ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { clearSelection(); selectedWall = i }
            }
            ForEach(Array(shape.corners.indices), id: \.self) { i in
                Rectangle()
                    .accessibilityLabel("Corner \(i + 1)")
                    .accessibilityAddTraits(i == selectedCorner ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { clearSelection(); selectedCorner = i }
            }
            ForEach(shape.openings) { o in
                Rectangle()
                    .accessibilityLabel(o.kind.label)
                    .accessibilityAddTraits(o.id == selectedOpening ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { clearSelection(); selectedOpening = o.id }
            }
        }
    }

    private func changed(_ value: DragGesture.Value, _ t: PlanTransform) {
        if drag == nil {
            drag = hit(value.startLocation, t)
            switch drag {
            case .corner(let i): clearSelection(); selectedCorner = i
            case .opening(let id): clearSelection(); selectedOpening = id
            default: break
            }
        }
        let p = t.cm(value.location)
        switch drag {
        case .corner(let i):
            shape.moveCorner(i, x: p.x, z: p.z)
        case .opening(let id):
            guard let k = shape.openings.firstIndex(where: { $0.id == id }) else { return }
            let near = shape.nearestEdge(x: p.x, z: p.z)
            shape.openings[k].edge = near.edge
            shape.openings[k].position = near.position
        default: break
        }
    }

    private func ended(_ value: DragGesture.Value, _ t: PlanTransform) {
        defer { drag = nil }
        // A tap (not a drag) on a wall, the floor or empty space changes what's selected.
        guard hypot(value.translation.width, value.translation.height) < 6 else { return }
        switch drag {
        case .wall(let i): clearSelection(); selectedWall = i
        case .room: clearSelection(); roomSelected = true
        case .empty: clearSelection()
        default: break
        }
    }

    /// Corners first, then doors and windows, then a wall (its label or the line), then the floor.
    private func hit(_ point: CGPoint, _ t: PlanTransform) -> DragTarget {
        let reach = Size.tapTarget / 2
        func dist(_ x: Double, _ z: Double) -> Double { hypot(t.point(x, z).x - point.x, t.point(x, z).y - point.y) }
        if let i = shape.corners.indices.min(by: { dist(shape.corners[$0].x, shape.corners[$0].z) < dist(shape.corners[$1].x, shape.corners[$1].z) }),
           dist(shape.corners[i].x, shape.corners[i].z) < reach {
            return .corner(i)
        }
        for o in shape.openings {
            if let p = shape.placement(of: o), dist(p.center.x, p.center.z) < reach { return .opening(o.id) }
        }
        for e in shape.edges where e.length >= 50 {
            let at = labelPoint(e, t)
            if hypot(at.x - point.x, at.y - point.y) < reach { return .wall(e.index) }
        }
        for e in shape.edges {
            let a = t.point(e.a.x, e.a.z), b = t.point(e.b.x, e.b.z)
            let vx = b.x - a.x, vy = b.y - a.y
            let len2 = vx * vx + vy * vy
            let u = len2 > 0 ? max(0, min(1, ((point.x - a.x) * vx + (point.y - a.y) * vy) / len2)) : 0
            if hypot(point.x - (a.x + u * vx), point.y - (a.y + u * vy)) < reach * 0.7 { return .wall(e.index) }
        }
        let p = t.cm(point)
        if shape.contains(x: p.x, z: p.z) { return .room }
        return .empty
    }

    // MARK: Controls

    /// Adds a door, closet or window to the chosen wall, selected and ready to slide along it.
    private func addOpening(_ kind: RoomShape.Opening.Kind, onWall edge: Int) {
        let taken = shape.openings.filter { $0.edge == edge }.count
        let o = RoomShape.Opening(kind: kind, edge: edge, position: taken == 0 ? 0.5 : 0.25 + 0.5 * Double(taken % 2),
                                  width: kind.isDoorLike ? RoomShape.defaultDoorWidth : RoomShape.defaultWindowWidth)
        shape.openings.append(o)
        clearSelection()
        selectedOpening = o.id
    }

    /// Changes a wall's length by stretching the room along that wall, so the corners stay square.
    private func setLength(ofWall i: Int, to newLength: Double) {
        guard i < shape.corners.count else { return }
        let e = shape.edges[i]
        guard e.length > 0 else { return }
        let ratio = newLength / e.length
        let b = shape.bounds
        if abs(e.dx) > 1 && abs(e.dz) > 1 {
            shape = shape.scaled(toWidth: b.maxX * ratio, length: b.maxZ * ratio)
        } else if abs(e.dx) >= abs(e.dz) {
            shape = shape.scaled(toWidth: b.maxX * ratio, length: b.maxZ)
        } else {
            shape = shape.scaled(toWidth: b.maxX, length: b.maxZ * ratio)
        }
    }

    private func wallControls(_ i: Int) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            lengthRow("Length",
                      value: Binding(get: { i < shape.corners.count ? shape.edges[i].length : 0 },
                                     set: { setLength(ofWall: i, to: $0) }),
                      range: 50...2000)
            // Adding is one button with a plus; the choice of what to add is in its sheet.
            Button { sheet = .add(wall: i) } label: { Label("Add to this wall", systemImage: "plus") }
                .buttonStyle(.app(.neutral))
        }
    }

    /// The shapes as large drawings, two by two. Picking one applies it and closes the sheet.
    private var shapeSheet: some View {
        let current = shape.matchingPreset()
        return VStack(alignment: .leading, spacing: Space.l) {
            Text("Room shape").textRole(.screenTitle).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.m), GridItem(.flexible())], spacing: Space.m) {
                ForEach(RoomShape.Preset.allCases) { preset in
                    shapeTile(preset, on: current == preset)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Space.page)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appSheet()
        .presentationDetents([.height(400)])
    }

    private func shapeTile(_ preset: RoomShape.Preset, on: Bool) -> some View {
        Button {
            sheet = nil
            let b = shape.bounds
            shape = .preset(preset, width: b.maxX, length: b.maxZ)
            clearSelection()
        } label: {
            VStack(spacing: Space.m) {
                PresetOutline(corners: RoomShape.preset(preset, width: 400, length: 320).corners)
                    .stroke(on ? Color.onAccent : Color.textPrimary, style: StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                    .frame(width: 64, height: 50)
                Text(preset.label)
                    .font(.bodyStrong).lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(on ? Color.onAccent : Color.textPrimary)
            }
            .padding(.vertical, Space.l)
            .padding(.horizontal, Space.s)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(on ? Color.accent : Color.surfaceMuted))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preset.label)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }

    private func openingControls(_ o: RoomShape.Opening) -> some View {
        let k = shape.openings.firstIndex { $0.id == o.id }!
        let range = switch o.kind {
        case .door: RoomShape.doorWidthRange
        case .closet: RoomShape.closetWidthRange
        case .window: RoomShape.windowWidthRange
        }
        // The scan can't tell a closet from a door, and reads a glass wall as a window: Type says
        // what it really is, and Delete leaves the plain wall.
        return VStack(spacing: 0) {
            Button { sheet = .type(o.id) } label: {
                HStack(spacing: Space.m) {
                    Text("Type").textRole(.body)
                    Spacer()
                    Text(o.kind.label).textRole(.secondary)
                    RowChevron()
                }
                .frame(minHeight: Size.row)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Hairline()
            lengthRow("Width",
                      value: Binding(get: { k < shape.openings.count ? shape.openings[k].width : 0 },
                                     set: { if k < shape.openings.count { shape.openings[k].width = $0 } }),
                      range: range)
            if o.kind == .door {
                Hairline()
                row("Opens") {
                    HStack(spacing: Space.s) {
                        AppChip(title: "In", isSelected: o.swingsIn) { if k < shape.openings.count { shape.openings[k].swingsIn = true } }
                        AppChip(title: "Out", isSelected: !o.swingsIn) { if k < shape.openings.count { shape.openings[k].swingsIn = false } }
                    }
                }
                Hairline()
                row("Hinge") {
                    HStack(spacing: Space.s) {
                        AppChip(title: "Left", isSelected: !o.hingeAtEnd) { if k < shape.openings.count { shape.openings[k].hingeAtEnd = false } }
                        AppChip(title: "Right", isSelected: o.hingeAtEnd) { if k < shape.openings.count { shape.openings[k].hingeAtEnd = true } }
                    }
                }
            }
            Hairline()
            deleteRow("Delete \(o.kind.label.lowercased())") {
                selectedOpening = nil
                if k < shape.openings.count { shape.openings.remove(at: k) }
            }
        }
    }

    private func cornerControls(_ i: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // Stacked: the label on its own line, then the four arrows spread across the panel.
            Text("Move").textRole(.body)
            HStack(spacing: 0) {
                nudge(i, dx: -1, dz: 0, "arrow.left", "Move corner left").frame(maxWidth: .infinity)
                nudge(i, dx: 0, dz: -1, "arrow.up", "Move corner toward the back").frame(maxWidth: .infinity)
                nudge(i, dx: 0, dz: 1, "arrow.down", "Move corner toward the front").frame(maxWidth: .infinity)
                nudge(i, dx: 1, dz: 0, "arrow.right", "Move corner right").frame(maxWidth: .infinity)
            }
            .padding(.top, Space.m)
            .padding(.bottom, Space.l)
            if shape.corners.count > 3 {
                Hairline()
                deleteRow("Delete corner") {
                    selectedCorner = nil
                    shape.removeCorner(i)
                }
            }
        }
    }

    private func nudge(_ i: Int, dx: Double, dz: Double, _ symbol: String, _ label: String) -> some View {
        IconButton(symbol: symbol, label: label, filled: true) {
            let c = shape.corners[i]
            shape.moveCorner(i, x: c.x + dx * RoomShape.snap, z: c.z + dz * RoomShape.snap)
        }
    }
}

/// A length being typed: what it's called, its value now, its limits, and where the result goes.
private struct LengthEntry: Identifiable {
    let id = UUID()
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let apply: (Double) -> Void
}

/// Type a length: feet and inches, or centimetres.
private struct LengthEntrySheet: View {
    let entry: LengthEntry
    let units: UnitSystem
    @Environment(\.dismiss) private var dismiss
    @State private var major = ""
    @State private var minor = ""
    @FocusState private var focus: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text(entry.title).textRole(.screenTitle).accessibilityAddTraits(.isHeader)
            HStack(spacing: Space.l) {
                if units == .feet {
                    box($major, unit: "ft", name: "Feet")
                    box($minor, unit: "in", name: "Inches")
                } else {
                    box($major, unit: "cm", name: "Centimetres")
                }
            }
            Button("Done") { save() }
                .buttonStyle(.app(.primary))
            Spacer(minLength: 0)
        }
        .padding(Space.page)
        .frame(maxWidth: .infinity, alignment: .leading)
        .appSheet()
        // Tall enough that the number pad doesn't cover Done.
        .presentationDetents([.fraction(0.75)])
        .onAppear {
            if units == .feet {
                let inches = Int((entry.value / 2.54).rounded())
                major = "\(inches / 12)"
                minor = "\(inches % 12)"
                focus = "ft"
            } else {
                major = "\(Int(entry.value.rounded()))"
                focus = "cm"
            }
        }
    }

    private func box(_ text: Binding<String>, unit: String, name: String) -> some View {
        HStack(spacing: Space.s) {
            TextField("", text: text)
                .keyboardType(.numberPad)
                .textFieldStyle(.app)
                .focused($focus, equals: unit)
                .accessibilityLabel(name)
            Text(unit).textRole(.secondary)
        }
    }

    private func save() {
        let a = Double(major) ?? 0, b = Double(minor) ?? 0
        let cm = units == .feet ? a * 30.48 + b * 2.54 : a
        if cm > 0 { entry.apply(min(max(cm, entry.range.lowerBound), entry.range.upperBound)) }
        dismiss()
    }
}

/// A preset's outline, drawn small for the shape tiles.
private struct PresetOutline: Shape {
    let corners: [RoomShape.Corner]

    func path(in rect: CGRect) -> Path {
        let maxX = corners.map(\.x).max() ?? 1, maxZ = corners.map(\.z).max() ?? 1
        let scale = min(rect.width / max(maxX, 1), rect.height / max(maxZ, 1))
        let dx = rect.minX + (rect.width - maxX * scale) / 2, dy = rect.minY + (rect.height - maxZ * scale) / 2
        var path = Path()
        for (n, c) in corners.enumerated() {
            let p = CGPoint(x: dx + c.x * scale, y: dy + c.z * scale)
            if n == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }
}

/// The little drawings used in the sheets, matching how each thing looks on the plan.
private struct PlanGlyph: View {
    enum Kind { case door, closet, window, corner }
    let kind: Kind

    var body: some View {
        Canvas { c, _ in
            let line = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            switch kind {
            case .door:
                var leaf = Path()
                leaf.move(to: CGPoint(x: 11, y: 29)); leaf.addLine(to: CGPoint(x: 29, y: 29))
                c.stroke(leaf, with: .color(.textPrimary), style: line)
                var swing = Path()
                swing.addArc(center: CGPoint(x: 11, y: 29), radius: 18, startAngle: .degrees(0), endAngle: .degrees(-90), clockwise: true)
                c.stroke(swing, with: .color(.textSecondary), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 3]))
            case .closet:
                var fold = Path()
                fold.move(to: CGPoint(x: 8, y: 23))
                for (x, y) in [(14.0, 17.0), (20.0, 23.0), (26.0, 17.0), (32.0, 23.0)] { fold.addLine(to: CGPoint(x: x, y: y)) }
                c.stroke(fold, with: .color(.textPrimary), style: line)
            case .window:
                c.stroke(Path(roundedRect: CGRect(x: 8, y: 17, width: 24, height: 6), cornerRadius: 2), with: .color(.textPrimary), style: line)
            case .corner:
                var walls = Path()
                walls.move(to: CGPoint(x: 13, y: 31)); walls.addLine(to: CGPoint(x: 13, y: 13)); walls.addLine(to: CGPoint(x: 31, y: 13))
                c.stroke(walls, with: .color(.textPrimary), style: line)
                let dot = Path(ellipseIn: CGRect(x: 8, y: 8, width: 10, height: 10))
                c.fill(dot, with: .color(.surface))
                c.stroke(dot, with: .color(.accent), lineWidth: 2)
            }
        }
        .frame(width: Size.iconCircle, height: Size.iconCircle)
        .background(Color.surface, in: Circle())
        .accessibilityHidden(true)
    }
}

/// "Walls, door & windows" from the room plan: edit the outline and ceiling height, then save.
struct ShapeEditorSheet: View {
    let room: Room
    @Environment(\.dismiss) private var dismiss
    @Environment(SyncEngine.self) private var sync
    @State private var shape = RoomShape.rectangle(width: 340, length: 380)
    @State private var height = 250.0

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    ShapeEditor(shape: $shape, units: room.unitSystem, ceiling: $height)
                }
                .pagePadding()
            }
            .appSheet()
            .appNavigation("Walls, doors & windows")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        room.shape = shape
                        room.heightCm = Int(height.rounded())
                        sync.save(room)
                        dismiss()
                    }
                    .disabled(shape.selfIntersects)
                }
            }
            .onAppear {
                shape = room.shape
                height = Double(room.heightCm)
            }
        }
    }
}
