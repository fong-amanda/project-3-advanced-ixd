import SwiftUI

/// Enter a five-letter code (or arrive from an invite link) and join as the guest. The person who
/// shared the room already named you, so you join with that name (and can change it later on the
/// People tab). Only a room shared without a name asks for one.
struct JoinRoomSheet: View {
    var onJoined: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(SyncEngine.self) private var sync
    @State private var code: String
    @State private var peek: RoomPeek?
    /// Only used when the host didn't name the guest.
    @State private var name = Identity.name
    @State private var error: String?
    @State private var busy = false
    @FocusState private var codeFocused: Bool

    init(initialCode: String, onJoined: @escaping (UUID) -> Void) {
        _code = State(initialValue: RoomCode.normalize(initialCode))
        self.onJoined = onJoined
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xl) {
                    if !sync.isShared {
                        ContentUnavailableView("Joining needs sharing turned on",
                                               systemImage: "icloud.slash",
                                               description: Text("This build has no Supabase keys yet. Add them to Supabase.plist."))
                    } else if let peek {
                        found(peek)
                    } else {
                        enterCode
                    }
                }
                .padding(Space.page)
            }
            .appSheet()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .task {
                if code.count == 5 { await find() } else { codeFocused = true }
            }
        }
    }

    private var enterCode: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text("Join a room").font(.screenTitle)
            Text("Five letters and numbers, from the person who shared the room.").textRole(.secondary)
            TextField("K7M2Q", text: $code, prompt: Text("K7M2Q").foregroundStyle(Color.textSecondary))
                .font(.code)
                .kerning(Tracking.code)
                .multilineTextAlignment(.center)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .focused($codeFocused)
                .padding(.vertical, Space.m)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: Radius.tile))
                .overlay(RoundedRectangle(cornerRadius: Radius.tile).strokeBorder(Color.outlineStrong, lineWidth: Stroke.regular))
                .onChange(of: code) { _, new in
                    let normal = RoomCode.normalize(new)
                    if normal != new { code = normal }
                    error = nil
                }
                .onSubmit { Task { await find() } }
            if let error { Text(error).textRole(.error) }
            Button { Task { await find() } } label: {
                if busy { ProgressView() } else { Text("Find room") }
            }
            .buttonStyle(.app)
            .disabled(code.count < 5 || busy)
        }
    }

    private func found(_ peek: RoomPeek) -> some View {
        VStack(alignment: .leading, spacing: Space.l) {
            if peek.isHost {
                Text("This is your room").font(.screenTitle)
                Text("You created \(peek.name). Open it from your rooms.").textRole(.secondary)
                Button("Open \(peek.name)") { dismiss(); onJoined(peek.id) }.buttonStyle(.app)
            } else {
                Text("Join room").font(.screenTitle)
                HStack(spacing: Space.m) {
                    Avatar(name: peek.hostName, role: .host)
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(peek.name).textRole(.bodyStrong)
                        Text("Shared by \(peek.hostName)").textRole(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                if Self.givenName(peek) == nil {
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel("Your first name")
                        TextField("Your name", text: $name, prompt: Text("Your name").foregroundStyle(Color.textSecondary))
                            .textContentType(.givenName)
                            .textFieldStyle(.app)
                    }
                }
                if let error { Text(error).textRole(.error) }
                Button { Task { await join(peek) } } label: {
                    if busy { ProgressView() } else { Text("Join the room") }
                }
                .buttonStyle(.app)
                .disabled(joinName(peek).isEmpty || busy)
                Button("Use a different code") { self.peek = nil; code = "" }
                    .buttonStyle(.app(.primary, size: .compact))
            }
        }
    }

    private func find() async {
        guard code.count == 5 else {
            error = "Room codes have five letters and numbers."
            return
        }
        busy = true
        defer { busy = false }
        do {
            peek = try await sync.peekRoom(code: code)
        } catch {
            self.error = SyncError.describe(error)
        }
    }

    private func join(_ peek: RoomPeek) async {
        busy = true
        defer { busy = false }
        do {
            let id = try await sync.joinRoom(code: code, name: joinName(peek))
            dismiss()
            onJoined(id)
        } catch {
            self.error = SyncError.describe(error)
        }
    }

    /// The name the host gave the guest, if any.
    private static func givenName(_ peek: RoomPeek) -> String? {
        let n = (peek.guestName ?? "").trimmed
        return n.isEmpty ? nil : n
    }

    private func joinName(_ peek: RoomPeek) -> String { Self.givenName(peek) ?? name.trimmed }
}
