import SwiftUI

/// A room on the home screen. Works out the photo and status line, then uses the shared RoomCard.
struct RoomSummaryCard: View {
    let room: Room
    let me: Role
    var tint: Tone = .sage
    var reservesMenuCorner = false
    @Environment(SyncEngine.self) private var sync

    var body: some View {
        RoomCard(name: room.name, plannedUse: useText, status: statusText,
                 progress: room.sortEnabled ? (progress ?? 0) : nil,
                 image: RoomPhotos.image(roomId: room.id, index: 0, revision: sync.photoRevision)
                    ?? UIImage(contentsOfFile: FileStore.thumbnailURL(room.id).path(percentEncoded: false)),
                 tint: tint, reservesMenuCorner: reservesMenuCorner)
    }

    /// Share of things decided, for the bar. None until something is listed.
    private var progress: Double? {
        let items = me == .guest ? SortRules.items(room.liveItems, belongingTo: .guest) : room.liveItems
        guard !items.isEmpty else { return nil }
        return Double(items.filter(\.isDecided).count) / Double(items.count)
    }

    /// "Bedroom → Study", or whichever of the two is known.
    private var useText: String {
        let now = room.currentUse.trimmingCharacters(in: .whitespaces)
        let next = room.futureUse == "Still deciding" ? "" : room.futureUse.trimmingCharacters(in: .whitespaces)
        if now.isEmpty || now.caseInsensitiveCompare(next) == .orderedSame { return next }
        return next.isEmpty ? now : "\(now) to \(next.prefix(1).lowercased() + next.dropFirst())"
    }

    /// One line: how far sorting is, then who it's waiting on, then layouts once there are some.
    /// "3 of 7 decided · waiting on Alex". Counts appear once; the bar under it shows the same share.
    private var statusText: String {
        if me == .guest && room.liveItems.isEmpty { return "Shared by \(room.name(of: .host))" }
        if RoomDrafts.contains(room.id) && room.liveItems.isEmpty { return "Draft" }
        // One fact, no separators: sorting progress, or who it's waiting on once your part is done.
        if room.sortEnabled {
            let items = me == .guest ? SortRules.items(room.liveItems, belongingTo: .guest) : room.liveItems
            if !items.isEmpty {
                let decided = items.filter(\.isDecided).count
                if decided == items.count { return "All \(items.count) sorted" }
                if me == .host, room.hasGuest {
                    let theirs = items.filter { !$0.isDecided && $0.owner == .guest }.count
                    if theirs == items.count - decided { return "Waiting on \(room.name(of: .guest))" }
                }
                return "\(decided) of \(items.count) sorted"
            }
            return "Nothing added yet"
        }
        let layouts = room.liveDesigns.filter { $0.locked || !$0.livePlacements.isEmpty }.count
        return layouts == 0 ? "No layouts yet" : "\(layouts) layout\(layouts == 1 ? "" : "s")"
    }
}

/// Rooms saved from setup with "Save as draft", remembered on this phone so their card can say so.
enum RoomDrafts {
    private static let key = "rooms.drafts"
    private static var ids: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func contains(_ id: UUID) -> Bool { ids.contains(id.uuidString) }
    static func mark(_ id: UUID) { UserDefaults.standard.set(ids + [id.uuidString], forKey: key) }
}
