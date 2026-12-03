import Foundation

/// The writes Room plan makes. Only the host edits plans; locked versions are never changed.
@MainActor
enum DesignActions {
    /// The plan the host edits ("Proposed layout"): the first unlocked design, created if needed.
    static func workingDesign(in room: Room, existing: [Design], sync: SyncEngine) -> Design {
        if let open = existing.filter({ !$0.locked }).min(by: { $0.sortOrder < $1.sortOrder }) { return open }
        let design = Design(room: room, name: Design.workingName, sortOrder: 0)
        sync.insert(design)
        sync.save(design)
        return design
    }

    /// Places a piece in an empty spot where it fits: the chosen free zone (turned to fit if needed),
    /// else the best free spot along a wall, turned 90° if that's the only way it fits. `fits` is
    /// false when there's no free spot; it's then put near the middle so it can be dragged somewhere.
    @discardableResult
    static func addPiece(_ piece: CatalogPiece, to design: Design, room: Room, items: [Item], zone: FreeZone?,
                         sync: SyncEngine) -> (placement: DesignPlacement, fits: Bool) {
        let W = Double(room.widthCm), L = Double(room.lengthCm)
        var x = W / 2, z = L * 0.55, yaw = 0.0
        var fits = true
        let resolved = DesignResolver.resolve(items: items, design: design, room: room)
        let others = resolved.entries.filter { !$0.isGhost && !$0.isFlat }
        if !piece.isFlat {
            if let zone {
                let r = zone.rect
                if (piece.w > r.w && piece.d <= r.w) || (r.d > r.w * 1.3 && piece.w > piece.d * 1.3) { yaw = 90 }
                x = ((r.x + r.w / 2) / 5).rounded() * 5
                z = ((r.z + r.d / 2) / 5).rounded() * 5
                let f = RoomGeometry.footprint(x: x, z: z, w: piece.w, d: piece.d, yawDeg: yaw)
                if f.x < 0 { x -= f.x }
                if f.z < 0 { z -= f.z }
                if f.maxX > W { x -= f.maxX - W }
                if f.maxZ > L { z -= f.maxZ - L }
                fits = PlacementCheck.problem(RoomGeometry.footprint(x: x, z: z, w: piece.w, d: piece.d, yawDeg: yaw),
                                              room: room, others: others) == nil
            } else {
                let obstacles = others.map(\.footprint)
                if let spot = RoomGeometry.freeSpot(w: piece.w, d: piece.d, avoiding: obstacles, roomWidth: W, roomLength: L,
                                                    inside: room.shape) {
                    (x, z) = spot
                } else if let spot = RoomGeometry.freeSpot(w: piece.d, d: piece.w, avoiding: obstacles, roomWidth: W, roomLength: L,
                                                           inside: room.shape) {
                    (x, z) = spot
                    yaw = 90
                } else {
                    (x, z) = RoomGeometry.fallbackSpot(roomWidth: W, roomLength: L, inside: room.shape)
                    fits = false
                }
            }
        }
        let placement = DesignPlacement(design: design, catalogId: piece.id, xCm: x.rounded(), zCm: z.rounded(), yawDeg: yaw)
        sync.insert(placement)
        sync.save(placement)
        touch(design, sync: sync)
        return (placement, fits)
    }

    /// Moves and turns a piece in one go (dragging and twisting in 3D).
    static func place(_ placement: DesignPlacement, x: Double, z: Double, yawDeg: Double, sync: SyncEngine) {
        placement.xCm = x
        placement.zCm = z
        placement.yawDeg = yawDeg
        sync.save(placement)
    }

    /// Turns a piece in 15° steps, sliding it back inside the walls if turning pushed it through one.
    static func rotate(_ placement: DesignPlacement, by deg: Double, piece: CatalogPiece, room: Room, sync: SyncEngine) {
        placement.yawDeg = PlacementCheck.snapYaw(placement.yawDeg + deg)
        let c = PlacementCheck.constrain(x: placement.xCm, z: placement.zCm, w: piece.w, d: piece.d,
                                         yaw: placement.yawDeg, room: room, snap: 0)
        placement.xCm = c.x
        placement.zCm = c.z
        sync.save(placement)
    }

    static func move(_ placement: DesignPlacement, x: Double, z: Double, sync: SyncEngine) {
        placement.xCm = x
        placement.zCm = z
        sync.save(placement)
    }

    static func turn(_ placement: DesignPlacement, sync: SyncEngine) {
        placement.yawDeg = (placement.yawDeg + 90).truncatingRemainder(dividingBy: 360)
        sync.save(placement)
    }

    /// Moves (and turns) a thing that's already in the room, in this plan only: the thing itself
    /// stays where it is in Sort and in "Current room" until it's moved for real.
    static func placeItem(_ item: Item, in design: Design, x: Double, z: Double, yawDeg: Double, sync: SyncEngine) {
        if let p = design.livePlacements.first(where: { $0.itemId == item.id }) {
            p.xCm = x
            p.zCm = z
            p.yawDeg = yawDeg
            p.hidden = false
            sync.save(p)
        } else {
            let p = DesignPlacement(design: design, itemId: item.id, xCm: x, zCm: z, yawDeg: yawDeg)
            sync.insert(p)
            sync.save(p)
        }
        touch(design, sync: sync)
    }

    /// "Hide": takes a real item out of this layout without touching Sort. It stays listed
    /// under Hidden (the eye button on the picture) and can be shown again where it was.
    static func hide(_ item: Item, in design: Design, at entry: PlanEntry, sync: SyncEngine) {
        if let p = design.livePlacements.first(where: { $0.itemId == item.id }) {
            p.hidden = true
            p.updatedAt = .now
            sync.save(p)
        } else {
            let p = DesignPlacement(design: design, itemId: item.id, xCm: entry.xCm, zCm: entry.zCm,
                                    yawDeg: entry.yawDeg, hidden: true)
            sync.insert(p)
            sync.save(p)
        }
        touch(design, sync: sync)
    }

    /// "Show": the item returns to this layout, where it was before it was hidden.
    static func unhide(_ item: Item, in design: Design, sync: SyncEngine) {
        for p in design.livePlacements where p.itemId == item.id && p.hidden {
            // Never moved before hiding: drop the change so it's simply where it is.
            if p.xCm == item.xCm && p.zCm == item.zCm && p.yawDeg == item.yawDeg {
                p.deletedAt = .now
            } else {
                p.hidden = false
            }
            p.updatedAt = .now
            sync.save(p)
        }
        touch(design, sync: sync)
    }

    static func remove(_ placement: DesignPlacement, sync: SyncEngine) {
        placement.deletedAt = .now
        sync.save(placement)
    }

    /// Drops a design's change for an item (e.g. after Sort marked it as leaving).
    static func clearPlacement(for item: Item, in design: Design, sync: SyncEngine) {
        for p in design.livePlacements where p.itemId == item.id {
            p.deletedAt = .now
            sync.save(p)
        }
    }

    /// "Save a version": a locked copy named "Version N".
    @discardableResult
    static func saveVersion(of design: Design, room: Room, existing: [Design], sync: SyncEngine) -> Design {
        let n = existing.filter { $0.locked && $0.name.hasPrefix("Version") }.count + 1
        return snapshot(design, named: "Version \(n)", room: room, existing: existing, sync: sync)
    }

    /// "Save", with the name typed for it.
    @discardableResult
    static func saveVersion(of design: Design, named name: String, room: Room, existing: [Design], sync: SyncEngine) -> Design {
        snapshot(design, named: name, room: room, existing: existing, sync: sync)
    }

    /// "Share plan with Alex": locks a copy (unless it's already locked) and points the room at it.
    @discardableResult
    static func share(_ design: Design, room: Room, existing: [Design], sync: SyncEngine) -> Design {
        let shared: Design
        if design.locked {
            shared = design
        } else {
            let n = existing.filter { $0.locked && $0.name.hasPrefix("Shared") }.count + 1
            shared = snapshot(design, named: "Shared \(n)", room: room, existing: existing, sync: sync)
        }
        room.sharedDesignId = shared.id
        sync.save(room)
        return shared
    }

    /// "Continue from this version": copies a saved version's pieces into the working plan.
    static func continueFrom(_ version: Design, room: Room, existing: [Design], sync: SyncEngine) -> Design {
        let working = workingDesign(in: room, existing: existing, sync: sync)
        for p in working.livePlacements { p.deletedAt = .now; sync.save(p) }
        copyPlacements(from: version, to: working, sync: sync)
        touch(working, sync: sync)
        return working
    }

    private static func snapshot(_ design: Design, named name: String, room: Room, existing: [Design], sync: SyncEngine) -> Design {
        let order = (existing.map(\.sortOrder).max() ?? 0) + 1
        let copy = Design(room: room, name: name, sortOrder: order)
        copy.locked = true
        sync.insert(copy)
        sync.save(copy)
        copyPlacements(from: design, to: copy, sync: sync)
        return copy
    }

    private static func copyPlacements(from source: Design, to target: Design, sync: SyncEngine) {
        for p in source.livePlacements {
            let copy = DesignPlacement(design: target, itemId: p.itemId, catalogId: p.catalogId,
                                       xCm: p.xCm, zCm: p.zCm, yawDeg: p.yawDeg, hidden: p.hidden)
            sync.insert(copy)
            sync.save(copy)
        }
    }

    private static func touch(_ design: Design, sync: SyncEngine) {
        sync.save(design)
    }
}
