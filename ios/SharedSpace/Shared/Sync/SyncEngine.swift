import Foundation
import Network
import Observation
import Supabase
import SwiftData
import UIKit

/// Keeps SwiftData (local cache) and Supabase (shared truth) in step.
///
/// * Writes are local-first: change the model, call `save(_:)`, and it uploads in the background.
///   Anything that fails to upload keeps `needsUpload = true` and is retried on next launch.
/// * While a room is open, Realtime streams the other person's changes into SwiftData, and
///   SwiftUI views using @Query or the model objects update by themselves.
/// * Conflicts: last write wins per row, using the client-written `updatedAt`.
@MainActor
@Observable
final class SyncEngine {
    let context: ModelContext

    private(set) var userId: UUID = Identity.userId
    private(set) var isSignedIn = false
    private(set) var isWorking = false
    var lastError: String?
    /// Set when a room photo couldn't be written to disk; RootView shows it.
    var photoSaveError: String?

    /// Users currently looking at the open room (from Realtime presence), including you.
    private(set) var presentUserIds: Set<UUID> = []
    /// Most recent change made by the other person, for the in-app banner.
    var activity: ActivityEvent?
    /// The decision (or suggestion) just made on this phone, for "Marked “Keep”. Undo".
    var lastDecision: DecisionUndo?
    /// The item just deleted on this phone, while "Deleted Chair. Undo" shows. It's hidden here but
    /// not yet deleted on the server (or its photo removed): that happens once the banner has gone.
    var pendingDelete: PendingDelete?
    /// The name of a room this person was removed from (or that was deleted), for the
    /// "You no longer have access to this room" message.
    var lostAccess: String?
    /// Bumped whenever a room photo arrives on disk, so views showing photos redraw.
    private(set) var photoRevision = 0
    /// Item photos downloading from Storage right now, or whose last download failed.
    private(set) var itemPhotoLoads: [UUID: PhotoLoad] = [:]
    enum PhotoLoad { case loading, failed }
    /// Items whose photo is being uploaded, downloaded or removed, so each runs once at a time.
    private var photoJobs: Set<UUID> = []

    private(set) var openRoomId: UUID?
    private var channel: RealtimeChannelV2?
    private var channelTasks: [Task<Void, Never>] = []

    var isShared: Bool { Backend.isConfigured }

    /// False while the phone has no internet. Changes keep saving on the phone and upload on return.
    private(set) var isOnline = true
    private let monitor = NWPathMonitor()
    /// The last sync problem shown, so the same one isn't shown over and over.
    private var lastShownError: (text: String, at: Date)?

    init(context: ModelContext) {
        self.context = context
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.connectivityChanged(online) }
        }
        monitor.start(queue: .main)
    }

    /// Back online: sign in if that never happened, upload what waited, and catch up on the other
    /// person's changes (Realtime reconnects by itself, but anything sent meanwhile was missed).
    private func connectivityChanged(_ online: Bool) {
        guard online != isOnline else { return }
        isOnline = online
        guard online, Backend.isConfigured else { return }
        Task {
            if isSignedIn { await refresh() } else { await start() }
        }
    }

    // MARK: - Startup

    func start() async {
        guard let client = Backend.client, !isSignedIn else { return }
        do {
            let session: Session
            if client.auth.currentSession != nil {
                // Already signed in on this phone. Never make a new anonymous account here: that
                // would lose every room this person is in. If refreshing fails (offline), try later.
                session = try await client.auth.session
            } else {
                session = try await client.auth.signInAnonymously()
            }
            adoptUserId(session.user.id)
            isSignedIn = true
            await pushPending()
            try await pullAllRooms()
        } catch {
            report(error)
        }
    }

    /// Rooms created before the first sign-in were stamped with the device id; move them over.
    private func adoptUserId(_ id: UUID) {
        let old = userId
        guard old != id else { return }
        for room in fetchAll(Room.self) where room.hostUserId == old && !room.existsRemotely {
            room.hostUserId = id
        }
        Identity.userId = id
        userId = id
        try? context.save()
    }

    func refresh() async {
        guard isSignedIn else { return }
        await pushPending()
        do { try await pullAllRooms() } catch { report(error) }
    }

    // MARK: - Local writes

    /// Call after changing any synced model. Stamps it, saves locally and uploads.
    func save(_ room: Room) {
        room.updatedAt = .now
        room.needsUpload = true
        persist()
        Task { await upload(room) }
    }

    func save(_ item: Item) {
        item.updatedAt = .now
        item.needsUpload = true
        persist()
        Task { await upload(item) }
    }

    func save(_ design: Design) {
        design.updatedAt = .now
        design.needsUpload = true
        persist()
        Task { await upload(design) }
    }

    func save(_ placement: DesignPlacement) {
        placement.updatedAt = .now
        placement.needsUpload = true
        persist()
        Task { await upload(placement) }
    }

    func insert(_ model: some PersistentModel) {
        context.insert(model)
    }

    private func persist() {
        do { try context.save() } catch { report(error) }
    }

    // MARK: - Rooms

    /// Creates a room locally and on the server. Retries with a new code on the rare collision.
    func createRoom(name: String, currentUse: String, futureUse: String, hostName: String) -> Room {
        let room = Room(code: RoomCode.make(), name: name, currentUse: currentUse, futureUse: futureUse,
                        hostUserId: userId, hostName: hostName)
        context.insert(room)
        persist()
        Task { await upload(room) }
        return room
    }

    enum RoomDeletion {
        /// Gone from this phone and the server (or there is no server).
        case deleted
        /// Gone from this phone; the server delete is queued until we're back online.
        case queued
    }

    /// Host only: permanently deletes the room and everything in it.
    ///
    /// * This phone: the SwiftData records (room, items, designs, placements — by cascade) and every
    ///   file in the room's folder (scan, 3D model, world map, room frame, geometry, photos, item photos).
    /// * The server: the room's files in Storage, then the room row, which removes its items, designs,
    ///   placements and memberships with it and frees the room code.
    /// Offline, the server half is queued (see `PendingRoomDeletions`) and retried on the next sync.
    func deleteRoom(_ room: Room) async -> RoomDeletion {
        guard room.role(of: userId) == .host else { await leave(room); return .deleted }
        let id = room.id
        if openRoomId == id { await closeRoom() }
        forgetLocally(room)
        guard Backend.isConfigured else { return .deleted }
        PendingRoomDeletions.add(id)
        return await pushRoomDeletion(id) ? .deleted : .queued
    }

    /// Guest: leave the room and forget it on this phone. The host's room stays as it is.
    func leave(_ room: Room) async {
        if let client = Backend.client, isSignedIn {
            do {
                try await client.rpc("leave_room", params: ["p_room": room.id.uuidString]).retry(enabled: false).execute()
            } catch { report(error) }
        }
        if openRoomId == room.id { await closeRoom() }
        forgetLocally(room)
    }

    /// Removes a room, its records and its files from this phone only.
    private func forgetLocally(_ room: Room) {
        let id = room.id
        FileStore.deleteRoomFolder(id)
        RoomPhotos.purge()
        PhotoCrops.purge()
        CaptureConsent.forget(id)
        context.delete(room)
        persist()
        photoRevision += 1
    }

    /// Deletes a room on the server: its Storage files first (the storage policies need the room to
    /// still exist to know you're its host), then the row. True once the server no longer has it.
    @discardableResult
    private func pushRoomDeletion(_ id: UUID) async -> Bool {
        guard let client = Backend.client, isSignedIn else { return false }
        let folder = id.uuidString.lowercased()
        do {
            let bucket = client.storage.from("rooms")
            var paths: [String] = []
            for sub in ["", "photos", "items"] {
                let prefix = sub.isEmpty ? folder : "\(folder)/\(sub)"
                let files = try await bucket.list(path: prefix, options: SearchOptions(limit: 1000))
                paths += files.filter { $0.id != nil }.map { "\(prefix)/\($0.name)" }   // id is nil for folders
            }
            if !paths.isEmpty { _ = try await bucket.remove(paths: paths) }
            try await client.rpc("delete_room", params: ["p_room": id.uuidString]).retry(enabled: false).execute()
            PendingRoomDeletions.remove(id)
            return true
        } catch {
            report(error)
            return false
        }
    }

    // MARK: - Archive (per person)

    /// Archives or unarchives a room for the person on this phone only. Nothing in the room changes,
    /// and the other person still sees it as before.
    func setArchived(_ room: Room, _ archived: Bool) {
        room.archived = archived
        room.archiveNeedsUpload = Backend.isConfigured
        persist()
        Task { await uploadArchive(room) }
    }

    private func uploadArchive(_ room: Room) async {
        guard let client = Backend.client, isSignedIn, room.archiveNeedsUpload else { return }
        // The membership row only exists once the room is on the server.
        if !room.existsRemotely { await upload(room) }
        let value = room.archived
        do {
            try await client.rpc("set_room_archived",
                                 params: ArchiveParams(pRoom: room.id, pArchived: value)).execute()
            if room.archived == value { room.archiveNeedsUpload = false }
            persist()
        } catch { report(error) }
    }

    /// This person's archive flags, from their own membership rows.
    private func pullArchiveFlags() async {
        guard let client = Backend.client, isSignedIn else { return }
        do {
            let rows: [MembershipDTO] = try await client.from("room_members").select("room_id, archived")
                .eq("user_id", value: userId.uuidString.lowercased()).execute().value
            for row in rows {
                guard let room = fetch(Room.self, id: row.roomId), !room.archiveNeedsUpload else { continue }
                room.archived = row.archived ?? false
            }
            persist()
        } catch {
            // An older database without the column: rooms simply stay unarchived.
            print("Archive flags not available:", error)
        }
    }

    func peekRoom(code: String) async throws -> RoomPeek {
        guard let client = Backend.client else { throw SyncError.notShared }
        if !isSignedIn { await start() }
        return try await client.rpc("peek_room", params: ["p_code": code]).retry(enabled: false).execute().value
    }

    func joinRoom(code: String, name: String) async throws -> UUID {
        guard let client = Backend.client else { throw SyncError.notShared }
        if !isSignedIn { await start() }
        let id: UUID = try await client.rpc("join_room", params: ["p_code": code, "p_name": name]).retry(enabled: false).execute().value
        Identity.name = name
        try await pullAllRooms()
        return id
    }

    /// Renames the person on this phone everywhere: this phone's name (used for new rooms and
    /// "here now"), and their name in every room they host or joined, for both people.
    func setMyName(_ name: String) async throws {
        let name = name.trimmed
        guard !name.isEmpty else { return }
        if let client = Backend.client {
            if !isSignedIn { await start() }
            try await client.rpc("set_my_name", params: ["p_name": name]).retry(enabled: false).execute()
        }
        Identity.name = name
        for room in fetchAll(Room.self) {
            if room.hostUserId == userId { room.hostName = name }
            if room.guestUserId == userId { room.guestName = name }
        }
        persist()
        // "Here now" on the other phone shows the new name too.
        if let ch = channel { try? await ch.track(PresenceState(userId: userId, name: name)) }
    }

    // MARK: - Guest and room code (host)

    /// Host: removes the guest. Their membership is deleted on the server, so they can no longer see
    /// or change the room, and the room gets a new code, so the old code and invite link stop working.
    func removeGuest(from room: Room) async throws {
        if let client = Backend.client, room.existsRemotely {
            if !isSignedIn { await start() }
            let code: String = try await client.rpc("remove_guest", params: ["p_room": room.id.uuidString])
                .retry(enabled: false).execute().value
            room.code = code
        } else {
            room.code = RoomCode.make()
        }
        room.guestUserId = nil
        room.guestName = nil
        room.guestJoinedAt = nil
        room.invitedAt = nil
        persist()
        presentUserIds = presentUserIds.filter { $0 == userId }
    }

    /// Host: a new room code. The old code and any invite link with it stop working.
    func newRoomCode(for room: Room) async throws {
        if let client = Backend.client, room.existsRemotely {
            if !isSignedIn { await start() }
            let code: String = try await client.rpc("new_room_code", params: ["p_room": room.id.uuidString])
                .retry(enabled: false).execute().value
            room.code = code
        } else {
            room.code = RoomCode.make()   // not on the server yet: it's inserted with this one
        }
        persist()
    }

    /// False when the server no longer lets this person see the room (removed, or the room was
    /// deleted); the room is then forgotten on this phone. nil when it couldn't be checked (offline).
    @discardableResult
    func checkAccess(_ roomId: UUID) async -> Bool? {
        guard let client = Backend.client, isSignedIn, let room = fetch(Room.self, id: roomId), room.existsRemotely,
              !room.needsUpload || room.role(of: userId) == .guest else { return nil }
        do {
            let rows: [IdRow] = try await client.from("rooms").select("id").eq("id", value: roomId.uuidString)
                .retry(enabled: false).execute().value
            guard rows.isEmpty, !PendingRoomDeletions.contains(roomId) else { return true }
            if room.role(of: userId) == .guest { lostAccess = room.name }
            if openRoomId == roomId { await closeRoom() }
            FileStore.deleteRoomFolder(roomId)
            CaptureConsent.forget(roomId)
            context.delete(room)
            persist()
            return false
        } catch {
            return nil
        }
    }

    // MARK: - Deleting an item (with Undo)

    /// Hides the item on this phone at once. The delete reaches the server (and its photo leaves
    /// Storage) only in `commitPendingDelete`, once the Undo banner has gone.
    func deleteWithUndo(_ item: Item) {
        commitPendingDelete()
        item.deletedAt = .now
        persist()
        pendingDelete = PendingDelete(itemId: item.id, name: item.name)
    }

    /// "Undo": the item comes back exactly as it was. Nothing had been sent, so the other phone never lost it.
    func undoPendingDelete() {
        guard let pending = pendingDelete else { return }
        pendingDelete = nil
        if let item = fetch(Item.self, id: pending.itemId) {
            item.deletedAt = nil
            persist()
        }
    }

    /// The banner has gone: delete it for good, on both phones.
    func commitPendingDelete() {
        guard let pending = pendingDelete else { return }
        pendingDelete = nil
        if let item = fetch(Item.self, id: pending.itemId), item.deletedAt != nil { save(item) }
    }

    // MARK: - Changing an item's photo

    /// A new photo for an item (no location or camera details, at most 600 px). Uploads with the item.
    func setPhoto(_ image: UIImage, for item: Item) {
        ItemPhotos.save(image, for: item)
        save(item)
    }

    /// Removes an item's photo, here and in Storage, so it shows its icon again on both phones.
    func removePhoto(of item: Item) async {
        let hadStored = item.photoUpdatedAt != nil
        ItemPhotos.removeLocal(item)
        item.photoPath = nil
        item.photoUploadPending = false
        item.photoCachedAt = nil
        persist()
        guard hadStored, let client = Backend.client, isSignedIn else {
            item.photoUpdatedAt = nil
            persist()
            return
        }
        await removeStoredPhoto(of: item, client: client)
    }

    func setLike(_ design: Design, liked: Bool, as role: Role) {
        if role == .host { design.hostLikes = liked } else { design.guestLikes = liked }
        persist()
        guard let client = Backend.client, isSignedIn else { return }
        Task {
            do {
                try await client.rpc("set_design_like",
                                     params: SetLikeParams(pDesign: design.id, pLiked: liked)).execute()
            } catch { report(error) }
        }
    }

    /// Guest's reaction to a plan version: "Looks good" (`note == nil`) or "One thing…" with a note.
    func setReaction(_ design: Design, ok: Bool, note: String?, as role: Role) {
        if role == .host { design.hostLikes = ok } else { design.guestLikes = ok }
        design.reactionNote = ok ? nil : note
        design.reactionAt = .now
        persist()
        guard let client = Backend.client, isSignedIn else { return }
        Task {
            do {
                try await client.rpc("set_design_reaction",
                                     params: SetReactionParams(pDesign: design.id, pOk: ok, pNote: ok ? nil : note)).execute()
            } catch { report(error) }
        }
    }

    // MARK: - Room photos

    /// Stores a room photo (JPEG) as photo `index`, locally first, then in Storage for the other phone.
    /// Saves a room photo on disk, links it to the room and uploads it. False if it couldn't be written.
    @discardableResult
    func savePhoto(_ jpeg: Data, index: Int, of room: Room) -> Bool {
        // No location or camera details on disk or in Storage, whichever path the photo came by.
        guard let jpeg = PhotoMetadata.stripped(jpeg) else {
            photoSaveError = "The photo couldn’t be saved without its location details, so it wasn’t saved. Try another photo."
            return false
        }
        do {
            try jpeg.write(to: FileStore.roomPhotoURL(room.id, index: index), options: .atomic)
        } catch {
            print("Photo save failed:", error)
            photoSaveError = "The photo couldn’t be saved on this device. Free up some storage and try again."
            return false
        }
        if index == 0 { try? jpeg.write(to: FileStore.thumbnailURL(room.id), options: .atomic) }
        photoRevision += 1
        if room.photoCount <= index { room.photoCount = index + 1 }
        save(room)
        Task { await uploadPhoto(roomId: room.id, index: index) }
        return true
    }

    private func uploadPhoto(roomId: UUID, index: Int) async {
        // Not on the server yet: inserting the room uploads its photos straight after.
        guard let client = Backend.client, isSignedIn, fetch(Room.self, id: roomId)?.existsRemotely == true,
              let data = try? Data(contentsOf: FileStore.roomPhotoURL(roomId, index: index)) else { return }
        do {
            try await client.storage.from("rooms").upload(
                FileStore.roomPhotoStoragePath(roomId, index: index), data: data,
                options: FileOptions(contentType: "image/jpeg", upsert: true))
        } catch { report(error) }
    }

    /// Downloads room photos this phone doesn't have yet (the host's photos, on the guest's phone).
    private func downloadMissingPhotos(of room: Room) async {
        guard let client = Backend.client, isSignedIn else { return }
        for index in 0..<min(room.photoCount, Room.maxPhotos) {
            let url = FileStore.roomPhotoURL(room.id, index: index)
            guard !FileStore.exists(url) else { continue }
            do {
                // Photos uploaded by an older build may still carry metadata; never keep it.
                let downloaded = try await client.storage.from("rooms").download(path: FileStore.roomPhotoStoragePath(room.id, index: index))
                guard let data = PhotoMetadata.stripped(downloaded) else { continue }
                try data.write(to: url, options: .atomic)
                if index == 0 { try? data.write(to: FileStore.thumbnailURL(room.id), options: .atomic) }
                photoRevision += 1
            } catch {
                // The host's upload may still be in flight; we try again on the next refresh.
                print("Photo not available yet:", error)
            }
        }
    }

    // MARK: - Item photos

    /// True while this item's photo is downloading (views show a spinner instead of a blank).
    func isLoadingPhoto(of item: Item) -> Bool { itemPhotoLoads[item.id] == .loading }

    /// Whether this phone looks after the item's photo in Storage: the host (who may replace or
    /// delete any item photo), or whoever took a photo here that hasn't uploaded yet.
    private func managesPhoto(of item: Item) -> Bool {
        item.photoUploadPending || item.room?.role(of: userId) == .host
    }

    /// Brings an item's photo in line with the server:
    /// * deleted item: remove its photo from Storage (host or uploader) and from a guest's phone;
    /// * photo here that isn't in Storage: upload it (new photo, offline, or the backfill);
    /// * newer photo in Storage than on this phone: download it.
    func syncPhoto(of item: Item) async {
        guard let client = Backend.client, isSignedIn, item.room != nil, !photoJobs.contains(item.id) else { return }
        photoJobs.insert(item.id)
        defer { photoJobs.remove(item.id) }

        if item.deletedAt != nil {
            if managesPhoto(of: item) {
                if item.photoUpdatedAt != nil { await removeStoredPhoto(of: item, client: client) }
            } else if item.photoCachedAt != nil || ItemPhotos.hasLocalFile(item) {
                ItemPhotos.removeLocal(item)
                item.photoCachedAt = nil
                persist()
            }
            return
        }
        let hasFile = ItemPhotos.hasLocalFile(item)
        if hasFile, managesPhoto(of: item), item.photoUploadPending || item.photoUpdatedAt == nil {
            await uploadPhoto(of: item, client: client)
        } else if let stamp = item.photoUpdatedAt, item.photoPath != nil,
                  !hasFile || !Self.sameStamp(item.photoCachedAt, stamp) {
            await downloadPhoto(of: item, stamp: stamp, client: client)
        }
    }

    private func uploadPhoto(of item: Item, client: SupabaseClient) async {
        let path = FileStore.itemPhotoStoragePath(roomId: item.roomId, itemId: item.id)
        let fileURL = ItemPhotos.localURL(item)
        let modified = (try? FileManager.default.attributesOfItem(atPath: fileURL.path(percentEncoded: false))[.modificationDate]) as? Date
        guard let data = ItemPhotos.uploadData(item) else { return }
        if !item.photoUploadPending { item.photoUploadPending = true; persist() }   // backfill: say so until it's up
        do {
            try await client.storage.from("rooms").upload(path, data: data,
                                                          options: FileOptions(contentType: "image/jpeg", upsert: true))
            let stamp = Self.stamp()
            try await client.from("items").update(ItemPhotoPatch(photoPath: path, photoUpdatedAt: stamp))
                .eq("id", value: item.id.uuidString).retry(enabled: false).execute()
            item.photoPath = path
            item.photoUpdatedAt = stamp
            item.photoCachedAt = stamp
            // A newer photo saved while this one was uploading still needs to go.
            let now = (try? FileManager.default.attributesOfItem(atPath: fileURL.path(percentEncoded: false))[.modificationDate]) as? Date
            if now == modified { item.photoUploadPending = false }
            persist()
        } catch { report(error) }
    }

    private func downloadPhoto(of item: Item, stamp: Date, client: SupabaseClient) async {
        guard let path = item.photoPath else { return }
        itemPhotoLoads[item.id] = .loading
        do {
            let url = try await client.storage.from("rooms").createSignedURL(path: path, expiresIn: 60)
            let (downloaded, response) = try await URLSession.shared.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  // Photos uploaded by an older build may still carry metadata; never keep it.
                  let data = PhotoMetadata.stripped(downloaded), UIImage(data: data) != nil,
                  ItemPhotos.write(data, for: item) else { throw URLError(.cannotDecodeContentData) }
            item.photoCachedAt = stamp
            persist()
            itemPhotoLoads[item.id] = nil
        } catch {
            // Shown as the item's icon; tried again on the next refresh, or when the item changes.
            print("Item photo not available:", error)
            itemPhotoLoads[item.id] = .failed
        }
    }

    /// The item was deleted: its photo leaves Storage too. Kept on this phone, so "Undo" can put it back.
    private func removeStoredPhoto(of item: Item, client: SupabaseClient) async {
        let path = FileStore.itemPhotoStoragePath(roomId: item.roomId, itemId: item.id)
        do {
            _ = try await client.storage.from("rooms").remove(paths: [path])
            try await client.from("items").update(ItemPhotoPatch(photoPath: item.photoPath, photoUpdatedAt: nil))
                .eq("id", value: item.id.uuidString).retry(enabled: false).execute()
            item.photoUpdatedAt = nil
            item.photoCachedAt = nil
            persist()
        } catch { report(error) }
    }

    /// Now, to the millisecond: what survives the trip through Postgres and back.
    private static func stamp() -> Date {
        Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 * 1000).rounded() / 1000)
    }

    private static func sameStamp(_ a: Date?, _ b: Date) -> Bool {
        guard let a else { return false }
        return abs(a.timeIntervalSince(b)) < 0.002
    }

    // MARK: - Upload

    /// A room's first insert, while it runs. Everything else that needs the room on the server
    /// (another save, its items, its photos) waits for this one instead of inserting it again.
    private var roomInserts: [UUID: Task<Void, Never>] = [:]

    private func upload(_ room: Room) async {
        guard let client = Backend.client, isSignedIn, room.role(of: userId) == .host else { return }
        if !room.existsRemotely {
            if let running = roomInserts[room.id] {
                await running.value
            } else {
                let task = Task { await insert(room, client: client) }
                roomInserts[room.id] = task
                await task.value
                roomInserts[room.id] = nil
            }
            // Changes made while it was being inserted still need to go, as an update.
            guard room.existsRemotely, room.needsUpload else { return }
        }
        let stamp = room.updatedAt
        do {
            try await client.from("rooms").update(RoomPatchDTO(room)).eq("id", value: room.id.uuidString).retry(enabled: false).execute()
            if room.updatedAt == stamp { room.needsUpload = false }
            persist()
        } catch { report(error) }
    }

    private func insert(_ room: Room, client: SupabaseClient) async {
        let stamp = room.updatedAt
        do {
            do {
                try await client.from("rooms").insert(RoomDTO(room), returning: .minimal).retry(enabled: false).execute()
            } catch let error as PostgrestError where error.code == "23505" {
                room.code = RoomCode.make()   // code already taken; try once more with a new one
                try await client.from("rooms").insert(RoomDTO(room), returning: .minimal).retry(enabled: false).execute()
            }
            room.existsRemotely = true
            if room.updatedAt == stamp { room.needsUpload = false }
            persist()
        } catch { report(error); return }
        // Photos saved before the room reached the server were turned away by the storage policies
        // (they check the room's members); send them now.
        for index in 0..<room.photoCount { await uploadPhoto(roomId: room.id, index: index) }
    }

    private func upload(_ item: Item) async {
        guard let client = Backend.client, isSignedIn else { return }
        // An item can't exist on the server before its room does.
        if let room = item.room, !room.existsRemotely { await upload(room) }
        let stamp = item.updatedAt
        do {
            try await client.from("items").upsert(ItemDTO(item), returning: .minimal).retry(enabled: false).execute()
            if item.updatedAt == stamp { item.needsUpload = false }
            persist()
        } catch { report(error); return }
        // The row exists now, so its photo can follow (the storage policies check the item).
        await syncPhoto(of: item)
    }

    private func upload(_ design: Design) async {
        guard let client = Backend.client, isSignedIn else { return }
        let stamp = design.updatedAt
        do {
            try await client.from("designs").upsert(DesignUpsertDTO(design), returning: .minimal).retry(enabled: false).execute()
            design.existsRemotely = true
            if design.updatedAt == stamp { design.needsUpload = false }
            persist()
        } catch { report(error) }
    }

    private func upload(_ placement: DesignPlacement) async {
        guard let client = Backend.client, isSignedIn else { return }
        // A placement can't exist on the server before its design does.
        if let design = placement.design, !design.existsRemotely { await upload(design) }
        let stamp = placement.updatedAt
        do {
            try await client.from("design_placements").upsert(PlacementDTO(placement), returning: .minimal).retry(enabled: false).execute()
            if placement.updatedAt == stamp { placement.needsUpload = false }
            persist()
        } catch { report(error) }
    }

    /// Retries everything that failed to upload earlier (offline, app killed, …).
    func pushPending() async {
        // Room deletions made offline go first, so nothing below re-uploads a deleted room.
        for id in PendingRoomDeletions.all { await pushRoomDeletion(id) }
        for room in fetchAll(Room.self) where room.needsUpload { await upload(room) }
        // Photos taken offline: upload any the server may be missing (upsert, so repeats are harmless).
        for room in fetchAll(Room.self) where room.role(of: userId) == .host && room.needsUpload {
            for index in 0..<room.photoCount { await uploadPhoto(roomId: room.id, index: index) }
        }
        for item in fetchAll(Item.self) where item.needsUpload && item.id != pendingDelete?.itemId { await upload(item) }
        // Item photos that never reached Storage (offline, or saved by a build that didn't upload
        // them: the one-time backfill for existing rooms), and photos still to download or remove.
        let settled = fetchAll(Item.self).filter { !$0.needsUpload }
        Task { for item in settled { await syncPhoto(of: item) } }
        for design in fetchAll(Design.self) where design.needsUpload { await upload(design) }
        for p in fetchAll(DesignPlacement.self) where p.needsUpload { await upload(p) }
        for room in fetchAll(Room.self) where room.archiveNeedsUpload { await uploadArchive(room) }
    }

    // MARK: - Download

    /// Fetches every room this person belongs to, and everything inside them.
    func pullAllRooms() async throws {
        guard let client = Backend.client, isSignedIn else { return }
        isWorking = true
        defer { isWorking = false }
        // A room deleted on this phone while offline stays deleted until the server catches up.
        let fetched: [RoomDTO] = try await client.from("rooms").select().retry(enabled: false).execute().value
        let remote = fetched.filter { !PendingRoomDeletions.contains($0.id) }
        let remoteIds = Set(remote.map(\.id))
        for dto in remote { applyRoom(dto) }
        // Forget rooms that were deleted or that we were removed from, files and all.
        for room in fetchAll(Room.self) where room.existsRemotely && !remoteIds.contains(room.id) && !room.needsUpload {
            // The guest was removed, or the host deleted the room: say so once.
            if room.role(of: userId) == .guest { lostAccess = room.name }
            if openRoomId == room.id { await closeRoom() }
            FileStore.deleteRoomFolder(room.id)
            CaptureConsent.forget(room.id)
            context.delete(room)
        }
        persist()
        await pullArchiveFlags()
        for dto in remote where dto.deletedAt == nil {
            try await pullContents(of: dto.id)
        }
    }

    func pullContents(of roomId: UUID) async throws {
        guard let client = Backend.client, isSignedIn else { return }
        let rid = roomId.uuidString
        let items: [ItemDTO] = try await client.from("items").select().eq("room_id", value: rid).retry(enabled: false).execute().value
        let designs: [DesignDTO] = try await client.from("designs").select().eq("room_id", value: rid).retry(enabled: false).execute().value
        let placements: [PlacementDTO] = try await client.from("design_placements").select().eq("room_id", value: rid).retry(enabled: false).execute().value
        items.forEach { applyItem($0, announce: false) }
        designs.forEach { applyDesign($0) }
        placements.forEach { applyPlacement($0) }
        persist()
        if let room = fetch(Room.self, id: roomId) {
            await downloadMissingPhotos(of: room)
            // In the background, so opening a room (and Realtime) doesn't wait for every photo.
            let items = room.items.filter { !$0.needsUpload }
            Task { for item in items { await syncPhoto(of: item) } }
        }
    }

    // MARK: - Realtime

    /// Starts streaming the other person's changes and presence for one room.
    func openRoom(_ roomId: UUID) async {
        guard let client = Backend.client, isSignedIn else { return }
        guard openRoomId != roomId else { return }
        await closeRoom()
        openRoomId = roomId
        // Removed from this room since the last sync: forget it now rather than show it.
        if await checkAccess(roomId) == false { return }
        try? await pullContents(of: roomId)

        let rid = roomId.uuidString.lowercased()
        let ch = client.channel("room:\(rid)")
        let inRoom = RealtimePostgresFilter.eq("room_id", value: rid)
        let roomChanges = ch.postgresChange(AnyAction.self, table: "rooms", filter: .eq("id", value: rid))
        let itemChanges = ch.postgresChange(AnyAction.self, table: "items", filter: inRoom)
        let designChanges = ch.postgresChange(AnyAction.self, table: "designs", filter: inRoom)
        let placementChanges = ch.postgresChange(AnyAction.self, table: "design_placements", filter: inRoom)
        let presence = ch.presenceChange()

        channelTasks = [
            Task { [weak self] in
                for await action in roomChanges {
                    // The host deleted the room: drop it (and its files) from this phone now.
                    if case .delete = action { try? await self?.pullAllRooms(); continue }
                    if let dto: RoomDTO = Self.record(action) {
                        self?.applyRoom(dto)
                        self?.persist()
                        if let self, let room = self.fetch(Room.self, id: dto.id) { await self.downloadMissingPhotos(of: room) }
                    }
                }
            },
            Task { [weak self] in
                for await action in itemChanges {
                    if let dto: ItemDTO = Self.record(action) {
                        self?.applyItem(dto, announce: true)
                        self?.persist()
                        if let self, let item = self.fetch(Item.self, id: dto.id) { await self.syncPhoto(of: item) }
                    }
                }
            },
            Task { [weak self] in
                for await action in designChanges {
                    if let dto: DesignDTO = Self.record(action) { self?.applyDesign(dto); self?.persist() }
                }
            },
            Task { [weak self] in
                for await action in placementChanges {
                    if let dto: PlacementDTO = Self.record(action) { self?.applyPlacement(dto); self?.persist() }
                }
            },
            Task { [weak self] in
                for await change in presence {
                    let joins = (try? change.decodeJoins(as: PresenceState.self)) ?? []
                    let leaves = (try? change.decodeLeaves(as: PresenceState.self)) ?? []
                    self?.presentUserIds.formUnion(joins.map(\.userId))
                    self?.presentUserIds.subtract(leaves.map(\.userId))
                }
            },
        ]

        channel = ch
        do {
            try await ch.subscribeWithError()
            try await ch.track(PresenceState(userId: userId, name: Identity.name))
        } catch {
            report(error)
        }
    }

    func closeRoom() async {
        commitPendingDelete()
        channelTasks.forEach { $0.cancel() }
        channelTasks = []
        if let ch = channel, let client = Backend.client {
            await client.removeChannel(ch)
        }
        channel = nil
        openRoomId = nil
        presentUserIds = []
    }

    func isPresent(_ userId: UUID?) -> Bool {
        guard let userId else { return false }
        return presentUserIds.contains(userId)
    }

    private static func record<T: Decodable>(_ action: AnyAction) -> T? {
        switch action {
        case .insert(let a): try? a.decodeRecord(as: T.self, decoder: JSONCoding.decoder)
        case .update(let a): try? a.decodeRecord(as: T.self, decoder: JSONCoding.decoder)
        case .delete: nil   // we only soft-delete, which arrives as an update
        }
    }

    // MARK: - Applying remote rows

    private func applyRoom(_ dto: RoomDTO) {
        guard !PendingRoomDeletions.contains(dto.id) else { return }
        if let local = fetch(Room.self, id: dto.id) {
            guard !(local.needsUpload && local.updatedAt > dto.updatedAt) else { return }
            local.apply(dto)
        } else if dto.deletedAt == nil {
            context.insert(Room(dto))
        }
    }

    private func applyItem(_ dto: ItemDTO, announce: Bool) {
        guard let room = fetch(Room.self, id: dto.roomId) else { return }
        // Deleted here a moment ago (Undo still showing): the other phone's copy doesn't bring it back.
        guard dto.id != pendingDelete?.itemId else { return }
        if let local = fetch(Item.self, id: dto.id) {
            guard !(local.needsUpload && local.updatedAt > dto.updatedAt) else { return }
            let before = ActivityEvent.Before(status: local.status, suggestion: local.suggestion,
                                              owner: local.owner, askedAt: local.askedAt)
            local.apply(dto)
            if announce {
                activity = ActivityEvent.describe(item: local, before: before, room: room, me: room.role(of: userId))
                    ?? activity
            }
        } else {
            let item = Item(dto, room: room)
            context.insert(item)
        }
    }

    private func applyDesign(_ dto: DesignDTO) {
        guard let room = fetch(Room.self, id: dto.roomId) else { return }
        if let local = fetch(Design.self, id: dto.id) {
            guard !(local.needsUpload && local.updatedAt > dto.updatedAt) else { return }
            local.apply(dto)
        } else {
            context.insert(Design(dto, room: room))
        }
    }

    private func applyPlacement(_ dto: PlacementDTO) {
        guard let design = fetch(Design.self, id: dto.designId) else { return }
        if let local = fetch(DesignPlacement.self, id: dto.id) {
            guard !(local.needsUpload && local.updatedAt > dto.updatedAt) else { return }
            local.apply(dto)
        } else {
            context.insert(DesignPlacement(dto, design: design))
        }
    }

    // MARK: - Fetch helpers

    func fetchAll<T: PersistentModel>(_ type: T.Type) -> [T] {
        (try? context.fetch(FetchDescriptor<T>())) ?? []
    }

    func fetch(_ type: Room.Type, id: UUID) -> Room? {
        try? context.fetch(FetchDescriptor<Room>(predicate: #Predicate { $0.id == id })).first
    }

    func fetch(_ type: Item.Type, id: UUID) -> Item? {
        try? context.fetch(FetchDescriptor<Item>(predicate: #Predicate { $0.id == id })).first
    }

    func fetch(_ type: Design.Type, id: UUID) -> Design? {
        try? context.fetch(FetchDescriptor<Design>(predicate: #Predicate { $0.id == id })).first
    }

    func fetch(_ type: DesignPlacement.Type, id: UUID) -> DesignPlacement? {
        try? context.fetch(FetchDescriptor<DesignPlacement>(predicate: #Predicate { $0.id == id })).first
    }

    // MARK: - Errors

    /// Records a sync problem and shows it once as a banner. Being offline isn't shown here: the
    /// offline bar already says so, and everything is retried when the phone is back online.
    private func report(_ error: Error) {
        // Not allowed any more: probably removed from the room. Check, and forget it if so.
        if let pg = error as? PostgrestError, pg.code == "42501" {
            Task { try? await pullAllRooms() }
        }
        let text = SyncError.describe(error)
        lastError = text
        #if DEBUG
        NSLog("Sync error: %@", "\(error)")
        #endif
        // Really offline: the offline bar already says so. Online but the server can't be reached
        // (a network that blocks it, the app not allowed mobile data): say that, once a minute.
        guard isOnline else { return }
        let shown = SyncError.isOffline(error) ? SyncError.unreachable : text
        if let last = lastShownError, last.text == shown, Date.now.timeIntervalSince(last.at) < 60 { return }
        lastShownError = (shown, .now)
        activity = ActivityEvent(text: shown, symbol: "exclamationmark.triangle", status: nil)
    }
}

/// Rooms the host deleted while offline, waiting for the server delete. Kept in UserDefaults so the
/// queue survives the app being closed.
enum PendingRoomDeletions {
    private static let key = "ss.pendingRoomDeletions"

    static var all: [UUID] { (UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(UUID.init(uuidString:)) }
    static func contains(_ id: UUID) -> Bool { all.contains(id) }

    static func add(_ id: UUID) {
        guard !contains(id) else { return }
        UserDefaults.standard.set((all + [id]).map(\.uuidString), forKey: key)
    }

    static func remove(_ id: UUID) {
        UserDefaults.standard.set(all.filter { $0 != id }.map(\.uuidString), forKey: key)
    }
}

/// The photo columns of an item, written only once the file is in Storage (or gone from it).
private struct ItemPhotoPatch: Encodable {
    @NullCodable var photoPath: String?
    @NullCodable var photoUpdatedAt: Date?
}

/// An item deleted on this phone while its Undo banner shows.
struct PendingDelete: Identifiable, Equatable {
    let id = UUID()
    let itemId: UUID
    let name: String
}

private struct IdRow: Decodable { let id: UUID }

private struct ArchiveParams: Encodable {
    let pRoom: UUID
    let pArchived: Bool
}

private struct SetLikeParams: Encodable {
    let pDesign: UUID
    let pLiked: Bool
}

private struct SetReactionParams: Encodable {
    let pDesign: UUID
    let pOk: Bool
    @NullCodable var pNote: String?
}

enum SyncError: LocalizedError {
    case notShared

    var errorDescription: String? {
        switch self {
        case .notShared: "Sharing isn’t set up in this build yet."
        }
    }

    static let offline = "You’re offline. Changes will sync when you’re back online."
    static let unreachable = "Couldn’t reach the sharing server. Check your Wi-Fi or mobile data. Changes will sync when it’s back."

    static func isOffline(_ error: Error) -> Bool {
        if let url = error as? URLError {
            return [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost,
                    .cannotConnectToHost, .dataNotAllowed, .internationalRoamingOff].contains(url.code)
        }
        return false
    }

    static func describe(_ error: Error) -> String {
        let text = "\(error)"
        if text.contains("room_not_found") { return "We couldn’t find that room. Check the code and try again." }
        if text.contains("bad_name") { return "Names can be 1 to 40 characters." }
        if text.contains("not_host") { return "Only the person who made this room can do that." }
        if text.contains("room_full") { return "Someone else has already joined this room. Ask the person who shared it." }
        if isOffline(error) { return offline }
        if (error as? URLError) != nil { return "Couldn’t reach the sharing server. Changes will sync when it’s back." }
        if let pg = error as? PostgrestError {
            switch pg.code {
            case "42501": return "Couldn’t sync that change: you’re no longer in this room."
            case "42P01", "42703", "PGRST202", "PGRST204":
                return "Sharing isn’t fully set up: run the latest supabase/schema.sql in the Supabase dashboard."
            default: return "Couldn’t sync a change. It will try again."
            }
        }
        if text.contains("anonymous_provider_disabled") || text.contains("Anonymous sign-ins are disabled") {
            return "Sharing isn’t fully set up: turn on anonymous sign-ins in Supabase."
        }
        return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
