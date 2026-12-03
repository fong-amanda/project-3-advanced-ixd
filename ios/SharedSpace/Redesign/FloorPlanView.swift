import SwiftUI

/// Top-down floor plan of a room and its things. Back wall at the top, like the prototype.
///
/// Interactive when the callbacks are set: tap a thing (or a freed-up zone) to select it, drag a
/// placed piece to move it. Dragging is never the only way: the piece bar has move buttons too.
struct FloorPlanView: View {
    let room: Room
    let entries: [PlanEntry]
    var showLabels = true
    /// Draw removed things as dashed outlines (otherwise they're left out).
    var showGhosts = false
    var selectedId: UUID?
    /// The piece just placed, outlined in the accent colour with a glow that pulses with `glow` (0…1).
    var highlightId: UUID? = nil
    var glow: Double = 0
    var onSelect: ((UUID?) -> Void)?
    var zones: [FreeZone] = []
    var selectedZone: Int?
    var onSelectZone: ((Int?) -> Void)?
    /// Called when a placed piece is dropped somewhere new (centre, in cm).
    var onMovePiece: ((UUID, Double, Double) -> Void)?
    /// What can be dragged; nil = only pieces placed in the plan.
    var movableIds: Set<UUID>? = nil

    @State private var drag: (id: UUID, dx: Double, dz: Double, x: Double, z: Double, moved: Bool)?

    var body: some View {
        GeometryReader { geo in
            let map = PlanMap(size: geo.size, room: room)
            Canvas { context, _ in draw(in: &context, map: map) }
                .contentShape(Rectangle())
                .gesture(gesture(map), including: onSelect == nil && onMovePiece == nil ? .subviews : .all)
        }
        .aspectRatio(CGFloat(room.widthCm) / CGFloat(max(room.lengthCm, 1)), contentMode: .fit)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityChildren {
            // Every thing on the plan, with where it stands ("Desk, staying"). Leaving things are
            // listed while they're drawn; only things still in the room can be selected. Each sits
            // over its drawing and is at least 44 × 44 points, like the touch area.
            GeometryReader { geo in
                let map = PlanMap(size: geo.size, room: room)
                ZStack(alignment: .topLeading) {
                    ForEach(entries.filter { !$0.isGhost || showGhosts }) { entry in
                        let r = map.rect(entry.footprint)
                        let w = max(r.width, Size.tapTarget), h = max(r.height, Size.tapTarget)
                        Group {
                            if onSelect != nil && !entry.isGhost {
                                Rectangle()
                                    .accessibilityLabel(entry.spokenName)
                                    .accessibilityValue(entry.problem ?? "")
                                    .accessibilityAddTraits(entry.id == selectedId ? [.isButton, .isSelected] : .isButton)
                                    .accessibilityAction { onSelect?(entry.id == selectedId ? nil : entry.id) }
                            } else {
                                Rectangle()
                                    .accessibilityLabel(entry.spokenName)
                                    .accessibilityValue(entry.problem ?? "")
                            }
                        }
                        .frame(width: w, height: h)
                        .position(x: r.midX, y: r.midY)
                    }
                }
            }
        }
    }

    // MARK: Drawing

    private func draw(in context: inout GraphicsContext, map: PlanMap) {
        let shape = room.shape
        let t = PlanTransform(scale: map.scale, origin: map.origin)
        ShapeDrawing.drawFloor(shape, t, fill: .surface, in: &context)

        for zone in zones {
            let r = map.rect(zone.rect)
            let on = zone.id == selectedZone
            context.fill(Path(roundedRect: r, cornerRadius: Radius.drawing), with: .color(Color.tintSage.opacity(on ? Opacity.zoneFillSelected : Opacity.zoneFill)))
            context.stroke(Path(roundedRect: r, cornerRadius: Radius.drawing), with: .color(.accent),
                           style: StrokeStyle(lineWidth: on ? Stroke.bold : Stroke.regular, dash: Stroke.dashed))
        }

        // Flat things (rugs) first, then ghosts, then everything standing on the floor, pieces last.
        let ordered = entries.filter { $0.isFlat && !$0.isGhost }
            + entries.filter { $0.isGhost && showGhosts }
            + entries.filter { !$0.isFlat && !$0.isGhost && $0.style != .newPiece }
            + entries.filter { !$0.isFlat && $0.style == .newPiece }

        for entry in ordered {
            var c = context
            let (x, z) = position(of: entry)
            c.translateBy(x: map.origin.x + x * map.scale, y: map.origin.y + z * map.scale)
            c.rotate(by: .degrees(entry.yawDeg))
            let rect = CGRect(x: -entry.widthCm * map.scale / 2, y: -entry.depthCm * map.scale / 2,
                              width: entry.widthCm * map.scale, height: entry.depthCm * map.scale)
            let shape = outline(entry, rect)
            style(entry, shape: shape, in: &c)
            if !entry.isGhost && !entry.isFlat { detail(entry, rect: rect, in: &c) }

            if showLabels && !entry.isFlat && min(rect.width, rect.height) > 22 {
                // What it is, as its icon in the middle: names overlap and get cut off at this size.
                c.rotate(by: .degrees(-entry.yawDeg))
                let symbol: String = if case .leaving(let status) = entry.style { status.icon }
                    else if entry.style == .hiddenInDesign { "eye.slash" } else { entry.kind.symbol }
                let side = min(min(rect.width, rect.height) * 0.42, 22)
                c.draw(Text(Image(systemName: symbol)).font(.system(size: side, weight: .medium))
                        .foregroundStyle(entry.isGhost ? Color.textSecondary : Color.textPrimary.opacity(0.75)),
                       at: .zero)
            }
        }

        if let id = highlightId, let entry = entries.first(where: { $0.id == id }) {
            let r = map.rect(entry.footprint).insetBy(dx: -4, dy: -4)
            let path = Path(roundedRect: r, cornerRadius: Radius.drawing + 4)
            if glow > 0 {
                context.stroke(path, with: .color(Color.accent.opacity(0.35 * glow)), lineWidth: Stroke.heavy + 10 * glow)
            }
            context.stroke(path, with: .color(.accent), lineWidth: Stroke.heavy)
        }

        ShapeDrawing.drawWalls(shape, t, in: &context)
        ShapeDrawing.drawOpenings(shape, t, in: &context)
    }

    private func position(of entry: PlanEntry) -> (Double, Double) {
        if let d = drag, d.id == entry.id, d.moved { return (d.x, d.z) }
        return (entry.xCm, entry.zCm)
    }

    private func style(_ entry: PlanEntry, shape: Path, in c: inout GraphicsContext) {
        let selected = entry.id == selectedId
        switch entry.style {
        case .normal:
            // Each kind of furniture in its own material colour, so a bed and a cabinet don't look alike.
            c.fill(shape, with: .color(entry.isFlat ? Color.material(entry.colorHex).opacity(Opacity.rugFill) : .surface))
            if !entry.isFlat { c.fill(shape, with: .color(Color.material(entry.colorHex).opacity(0.38))) }
            c.stroke(shape, with: .color(entry.isFlat ? .clear : .iconNeutral), lineWidth: Stroke.regular)
        case .moved:
            c.fill(shape, with: .color(.surface))
            c.fill(shape, with: .color(Color.material(entry.colorHex).opacity(0.38)))
            c.stroke(shape, with: .color(.iconNeutral), lineWidth: Stroke.bold)
        case .newPiece:
            // Added in this layout: sage, with a solid line. Dashed means leaving.
            c.fill(shape, with: .color(entry.isFlat ? Color.tintSage.opacity(Opacity.zoneFill) : .tintSage))
            if entry.problem != nil {
                c.stroke(shape, with: .color(.letGo), style: StrokeStyle(lineWidth: Stroke.bold, dash: Stroke.dashed))
            } else {
                c.stroke(shape, with: .color(.accent), lineWidth: Stroke.bold)
            }
        case .leaving(let status):
            c.stroke(shape, with: .color(status.color), style: StrokeStyle(lineWidth: Stroke.regular, dash: Stroke.dashed))
        case .hiddenInDesign:
            c.stroke(shape, with: .color(.textSecondary), style: StrokeStyle(lineWidth: Stroke.regular, dash: Stroke.dotted))
        }
        if selected { c.stroke(shape, with: .color(.accent), lineWidth: Stroke.heavy) }
    }

    /// The footprint's outline: round for things that are round from above, square-cornered otherwise.
    private func outline(_ entry: PlanEntry, _ rect: CGRect) -> Path {
        switch entry.kind {
        case .lamp, .plant, .pouf: Path(ellipseIn: rect)
        case .chair, .armchair, .sofa: Path(roundedRect: rect, cornerRadius: min(rect.width, rect.height) * 0.28)
        default: Path(roundedRect: rect, cornerRadius: Radius.drawing)
        }
    }

    /// A few lines that say what a shape is, seen from above: pillows on a bed, a chair's back,
    /// a tabletop's edge, a cabinet's doors.
    private func detail(_ entry: PlanEntry, rect: CGRect, in c: inout GraphicsContext) {
        let line = GraphicsContext.Shading.color(Color.iconNeutral.opacity(0.6))
        let w = rect.width, h = rect.height
        guard min(w, h) > 18 else { return }
        switch entry.kind {
        case .bed:
            let gap = w * 0.08, pw = (w - gap * 3) / 2, ph = min(h * 0.16, 20)
            for i in 0..<2 {
                let x = rect.minX + gap + CGFloat(i) * (pw + gap)
                c.stroke(Path(roundedRect: CGRect(x: x, y: rect.minY + h * 0.06, width: pw, height: ph), cornerRadius: ph / 3),
                         with: line, lineWidth: 1)
            }
            var fold = Path()
            fold.move(to: CGPoint(x: rect.minX, y: rect.minY + h * 0.32))
            fold.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + h * 0.32))
            c.stroke(fold, with: line, lineWidth: 1)
        case .chair, .armchair, .sofa, .bench:
            let back = CGRect(x: rect.minX + 2, y: rect.minY + 2, width: w - 4, height: max(h * 0.22, 4))
            c.stroke(Path(roundedRect: back, cornerRadius: 3), with: line, lineWidth: 1)
        case .desk, .table, .sideTable, .nightstand, .tvUnit:
            let inset = min(w, h) * 0.14
            c.stroke(Path(roundedRect: rect.insetBy(dx: inset, dy: inset), cornerRadius: 2), with: line, lineWidth: 1)
        case .bookshelf, .wardrobe, .dresser, .cabinet:
            var doors = Path()
            doors.move(to: CGPoint(x: rect.midX, y: rect.minY))
            doors.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            c.stroke(doors, with: line, lineWidth: 1)
        default:
            break
        }
    }

    // MARK: Touch

    private func gesture(_ map: PlanMap) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let p = map.cm(value.location)
                if drag == nil {
                    let start = map.cm(value.startLocation)
                    guard let hit = hit(start, scale: map.scale), movableIds?.contains(hit.id) ?? (hit.style == .newPiece),
                          onMovePiece != nil else {
                        drag = (UUID(), 0, 0, 0, 0, false)   // a tap or a pan that isn't on a piece
                        return
                    }
                    drag = (hit.id, hit.xCm - start.x, hit.zCm - start.z, hit.xCm, hit.zCm, false)
                }
                guard var d = drag, entries.contains(where: { $0.id == d.id }) else { return }
                if hypot(value.translation.width, value.translation.height) > 5 { d.moved = true }
                d.x = ((p.x + d.dx) / 5).rounded() * 5
                d.z = ((p.z + d.dz) / 5).rounded() * 5
                drag = d
            }
            .onEnded { value in
                defer { drag = nil }
                if let d = drag, d.moved, entries.contains(where: { $0.id == d.id }) {
                    onSelect?(d.id)
                    onMovePiece?(d.id, d.x, d.z)
                    return
                }
                guard hypot(value.translation.width, value.translation.height) < 8 else { return }
                let p = map.cm(value.location)
                if let hit = hit(p, scale: map.scale) {
                    onSelect?(hit.id == selectedId ? nil : hit.id)
                } else if let zone = zones.first(where: { p.x >= $0.rect.x && p.x <= $0.rect.maxX && p.z >= $0.rect.z && p.z <= $0.rect.maxZ }) {
                    onSelectZone?(zone.id == selectedZone ? nil : zone.id)
                } else {
                    onSelect?(nil)
                }
            }
    }

    /// Topmost thing under a point: pieces first, then things standing on the floor, then rugs.
    /// Small things get a touch area of at least 44 × 44 points around their centre.
    private func hit(_ p: (x: Double, z: Double), scale: Double) -> PlanEntry? {
        let candidates = entries.filter { !$0.isGhost }
        let order = candidates.filter { $0.style == .newPiece && !$0.isFlat }
            + candidates.filter { $0.style != .newPiece && !$0.isFlat }
            + candidates.filter(\.isFlat)
        let minCm = Size.tapTarget / max(scale, 0.01)
        return order.first { e in
            let f = e.footprint
            let padX = max(4, (minCm - f.w) / 2), padZ = max(4, (minCm - f.d) / 2)
            return p.x >= f.x - padX && p.x <= f.maxX + padX && p.z >= f.z - padZ && p.z <= f.maxZ + padZ
        }
    }

    private var accessibilitySummary: String {
        let shown = entries.filter { !$0.isGhost }.map(\.name)
        let size = "\(room.unitSystem.roomLength(Double(room.widthCm))) by \(room.unitSystem.roomLength(Double(room.lengthCm)))"
        return "Floor plan, \(size), showing " + (shown.isEmpty ? "an empty room" : shown.joined(separator: ", "))
    }
}

/// Converts between room centimetres and points in the plan view.
private struct PlanMap {
    let scale: Double
    let origin: CGPoint
    let roomRect: CGRect

    init(size: CGSize, room: Room) {
        let W = Double(room.widthCm), L = Double(room.lengthCm)
        scale = min(size.width / W, size.height / L)
        origin = CGPoint(x: (size.width - W * scale) / 2, y: (size.height - L * scale) / 2)
        roomRect = CGRect(x: origin.x, y: origin.y, width: W * scale, height: L * scale)
    }

    func cm(_ point: CGPoint) -> (x: Double, z: Double) {
        ((point.x - origin.x) / scale, (point.y - origin.y) / scale)
    }

    func rect(_ r: FloorRect) -> CGRect {
        CGRect(x: origin.x + r.x * scale, y: origin.y + r.z * scale, width: r.w * scale, height: r.d * scale)
    }
}
