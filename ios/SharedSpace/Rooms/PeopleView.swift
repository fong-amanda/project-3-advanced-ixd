import SwiftData
import SwiftUI

/// People tab: who's in the room, inviting someone, the room code.
/// Inviting is optional; a room works fine solo.
struct PeopleView: View {
    let room: Room
    @Environment(SyncEngine.self) private var sync
    @Environment(RoomSession.self) private var session
    @Environment(Router.self) private var router
    @Query private var items: [Item]
    @State private var showAddGuest = false
    @State private var showInvite = false
    @State private var copied = false
    @State private var showMyName = false
    @State private var confirmRemoveGuest = false
    @State private var guestOptions = false
    /// Chosen in the guest's sheet: confirm once that sheet has gone.
    @State private var removeChosen = false
    @State private var working = false

    init(room: Room) {
        self.room = room
        _items = Query(Item.live(in: room.id))
    }

    private var context: RoomContext { session.context(room, userId: sync.userId) }
    private var isHost: Bool { context.realRole == .host }
    private var guest: String { room.name(of: .guest) }
    /// The host can remove the other person (not while viewing as them).
    private var canManageGuest: Bool { isHost && room.hasGuest && !session.previewAsGuest }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.l) {
                Text("People").textRole(.sectionTitle).accessibilityAddTraits(.isHeader)

                if showsInviteCard { inviteCard }

                VStack(spacing: Space.xs) {
                    tappableRow(.host)
                    if room.hasGuest {
                        Hairline(inset: Space.l + Size.avatar + Space.m)
                        tappableRow(.guest)
                    }
                }
                .listGroup()

                if !waiting.isEmpty {
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel("Waiting")
                        // One card per kind of waiting: what it is, then the objects themselves.
                        ForEach(Array(waiting.enumerated()), id: \.offset) { _, row in
                            // To read, not to tap: no chevrons, nothing opens.
                            VStack(spacing: 0) {
                                Text(row.text).textRole(.bodyStrong)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, Space.l).padding(.vertical, Space.m)
                                    .frame(minHeight: Size.row)
                                ForEach(row.items) { item in
                                    Hairline(inset: Space.l)
                                    HStack(spacing: Space.m) {
                                        ItemThumb(item: item)
                                        Text(item.name).textRole(.body).multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, Space.l).padding(.vertical, Space.s)
                                    .frame(minHeight: Size.row)
                                }
                            }
                            .listGroup()
                        }
                    }
                }

                if sync.isShared {
                    KVRow(label: "Room code", value: room.code, valueFont: .codeSmall, tracking: Tracking.code) {
                        Button(copied ? "Copied" : "Copy") {
                            UIPasteboard.general.string = room.code
                            copied = true
                        }
                        .buttonStyle(.app(.neutral, size: .compact))
                    }
                    .accessibilityHint("Anyone with this code can join as the second person")
                    .onChange(of: room.code) { copied = false }
                } else {
                    Label("Sharing is off in this build, so the room stays on this iPhone.", systemImage: "icloud.slash")
                        .textRole(.secondary)
                }

                // Rows that open something. While viewing as the other person the page is what
                // they'd see; the banner on top switches back.
                if !session.previewAsGuest && isHost && (room.hasGuest || sync.isShared) {
                    VStack(spacing: 0) {
                        if room.hasGuest {
                            linkRow("View as \(guest)") { session.previewAsGuest = true }
                        }
                        // For an invite that went to the wrong person: the old code and link stop working.
                        if sync.isShared {
                            if room.hasGuest { Hairline(inset: Space.l) }
                            linkRow("Get a new code") { Task { await newCode() } }
                                .disabled(working)
                                .accessibilityHint("The old code and invite link stop working")
                        }
                    }
                    .listGroup()
                }
            }
            .pagePadding()
            .padding(.bottom, Size.floatingClearance)
        }
        .pageBackground()
        .roomChrome(room)
        .sheet(isPresented: $showAddGuest) {
            AddGuestSheet(room: room, items: items) { if sync.isShared { showInvite = true } }
        }
        .sheet(isPresented: $showInvite) { InviteSheet(room: room, items: items) }
        .sheet(isPresented: $showMyName) { MyNameSheet(current: room.name(of: context.realRole)) }
        // Tapping the other person: a choice sheet like "Add a room". The confirmation follows it.
        .sheet(isPresented: $guestOptions, onDismiss: {
            if removeChosen { removeChosen = false; confirmRemoveGuest = true }
        }) { guestSheet }
        .sheet(isPresented: $confirmRemoveGuest) {
            ConfirmSheet(title: "Remove \(guest)?",
                         message: "They’ll lose access to this room and its photos.",
                         confirmTitle: "Remove from room") {
                confirmRemoveGuest = false
                Task { await removeGuest() }
            } onCancel: { confirmRemoveGuest = false }
        }
        .onAppear {
            if session.showInviteOnPeople {
                session.showInviteOnPeople = false
                if sync.isShared { showInvite = true }
            }
        }
    }

    // MARK: Remove and new code

    /// The other person's name, then one row: remove them from the room.
    private var guestSheet: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            Text(guest).textRole(.screenTitle).accessibilityAddTraits(.isHeader)
            Button {
                removeChosen = true
                guestOptions = false
            } label: {
                HStack(spacing: Space.m) {
                    IconCircle(symbol: "person.badge.minus", tone: .brick)
                    Text("Remove \(guest) from room").font(TextRole.bodyStrong.font).foregroundStyle(Color.danger)
                    Spacer()
                    RowChevron()
                }
                .padding(.vertical, Space.m)
                .frame(minHeight: Size.row + Space.l)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(Space.page)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fittedSheet()
    }

    /// Removes the guest on the server (they lose access) and gives the room a new code.
    private func removeGuest() async {
        let name = guest
        working = true
        defer { working = false }
        do {
            try await sync.removeGuest(from: room)
            sync.activity = ActivityEvent(text: "Removed \(name). The room has a new code.", symbol: "person.badge.minus", status: nil)
        } catch {
            router.notice = Router.Notice(title: "Couldn’t remove \(name)", message: problem(error, doing: "remove them"))
        }
    }

    private func newCode() async {
        working = true
        defer { working = false }
        do {
            try await sync.newRoomCode(for: room)
            sync.activity = ActivityEvent(text: "New code \(room.code). The old one no longer works.", symbol: "key", status: nil)
        } catch {
            router.notice = Router.Notice(title: "Couldn’t get a new code", message: problem(error, doing: "get a new code"))
        }
    }

    private func problem(_ error: Error, doing: String) -> String {
        SyncError.isOffline(error) ? "You’re offline. Try again to \(doing) once you’re back online." : SyncError.describe(error)
    }

    // MARK: Invite

    /// Until the other person has joined, inviting them is the page's one filled button.
    private var showsInviteCard: Bool {
        guard isHost, !session.previewAsGuest else { return false }
        return !room.hasGuest || (!room.guestHasJoined && sync.isShared)
    }

    private var inviteCard: some View {
        let theirs = items.filter { $0.owner == .guest }.count
        return VStack(alignment: .leading, spacing: Space.m) {
            if room.hasGuest {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(theirs == 0 ? "\(guest) isn’t in this room yet"
                                     : "\(theirs) \(theirs == 1 ? "object here is" : "objects here are") \(SortRules.possessive(guest))")
                        .textRole(.bodyStrong)
                    if theirs > 0 { Text("\(guest) decides them after joining.").textRole(.secondary) }
                }
                Button { showInvite = true } label: {
                    Label(room.invitedAt == nil ? "Invite \(guest)" : "Invite \(guest) again", systemImage: "paperplane")
                }
                .buttonStyle(.app(.primary))
            } else {
                Text("Sort this room with someone").textRole(.bodyStrong)
                Button { showAddGuest = true } label: { Label("Invite someone", systemImage: "plus") }
                    .buttonStyle(.app(.primary))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: Space.l)
    }

    // MARK: Waiting

    /// What's held up between the two people, as this person sees it. Rows with nothing don't show.
    private var waiting: [(text: String, turn: SortView.Turn, items: [Item])] {
        guard room.hasGuest else { return [] }
        let me = context.me
        let other = room.name(of: me.other)
        let open = items.filter { !$0.isDecided }
        func objects(_ n: Int) -> String { n == 1 ? "1 object" : "\(n) objects" }
        var rows: [(text: String, turn: SortView.Turn, items: [Item])] = []
        let askedOfMe = open.filter { SortRules.isAskedOf($0, me: me) }
        if !askedOfMe.isEmpty { rows.append(("\(other) asked you about \(objects(askedOfMe.count))", .mine, askedOfMe)) }
        let suggested = open.filter { $0.suggestion != nil && $0.suggestedBy == me.other }
        if !suggested.isEmpty { rows.append(("\(other) suggested something for \(objects(suggested.count))", .mine, suggested)) }
        let theirs = open.filter { $0.owner == Owner(me.other) }
        if !theirs.isEmpty {
            rows.append(("\(objects(theirs.count)) \(theirs.count == 1 ? "is" : "are") \(SortRules.possessive(other)) to decide", .theirs, theirs))
        }
        let iAsked = open.filter { $0.askBy == me }
        if !iAsked.isEmpty { rows.append(("You asked \(other) about \(objects(iAsked.count))", .theirs, iAsked)) }
        return rows
    }

    /// A row that opens something: text and a chevron, like the Room tab's Details rows.
    private func linkRow(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.m) {
                Text(title).textRole(.body).multilineTextAlignment(.leading)
                Spacer(minLength: Space.m)
                RowChevron()
            }
            .padding(.horizontal, Space.l).padding(.vertical, Space.m)
            .frame(minHeight: Size.row)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Your own row opens "Your name"; the host's tap on the other person opens their options.
    /// Rows that open something get a chevron. While viewing as the other person, nothing opens.
    @ViewBuilder private func tappableRow(_ role: Role) -> some View {
        let isMe = role == context.realRole
        if session.previewAsGuest {
            personRow(role)
        } else if isMe {
            Button { showMyName = true } label: { personRow(role, opens: true) }
                .buttonStyle(.plain)
                .accessibilityHint("Change your name")
        } else if role == .guest && canManageGuest {
            Button { guestOptions = true } label: { personRow(role, opens: true) }
                .buttonStyle(.plain)
                .disabled(working)
                .accessibilityHint("Options for \(guest), like removing them from the room")
        } else {
            personRow(role)
        }
    }

    private func personRow(_ role: Role, opens: Bool = false) -> some View {
        let name = room.name(of: role)
        let isMe = role == context.realRole
        let userId = role == .host ? room.hostUserId : room.guestUserId
        return HStack(spacing: Space.m) {
            Avatar(name: name, role: role,
                   online: isMe || !sync.isShared ? nil : (userId == nil ? false : sync.isPresent(userId)))
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(isMe ? "\(name) (you)" : name).textRole(.bodyStrong)
                Text(statusLine(role, isMe: isMe)).textRole(.secondary)
            }
            Spacer()
            if opens { RowChevron() }
        }
        .padding(.horizontal, Space.l)
        .padding(.vertical, Space.m)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func statusLine(_ role: Role, isMe: Bool) -> String {
        if role == .host { return "Owner" }
        if room.guestHasJoined { return sync.isPresent(room.guestUserId) && !isMe ? "Here now" : "Joined" }
        if room.invitedAt != nil { return "Invited" }
        return sync.isShared ? "Not invited yet" : "Sorting on this phone only"
    }
}

/// "Invite someone" from anywhere in a room: name them (and say whose things are in the room),
/// then send or copy the invite with the room code.
private struct InviteFlow: ViewModifier {
    @Binding var isPresented: Bool
    let room: Room
    let items: [Item]
    @Environment(SyncEngine.self) private var sync
    @State private var showInvite = false

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $isPresented) {
                AddGuestSheet(room: room, items: items) { if sync.isShared { showInvite = true } }
            }
            .sheet(isPresented: $showInvite) { InviteSheet(room: room, items: items) }
    }
}

extension View {
    func inviteFlow(isPresented: Binding<Bool>, room: Room, items: [Item]) -> some View {
        modifier(InviteFlow(isPresented: isPresented, room: room, items: items))
    }
}

/// Before anyone is invited, the room's tag on things that are "Someone else’s": invite them to decide.
/// Dismissed per room with "Not now".
enum InviteNudge {
    private static func key(_ room: Room) -> String { "inviteNudge.dismissed.\(room.id.uuidString)" }
    static func isDismissed(_ room: Room) -> Bool { UserDefaults.standard.bool(forKey: key(room)) }
    static func dismiss(_ room: Room) { UserDefaults.standard.set(true, forKey: key(room)) }

    /// Show a prompt: nobody invited yet, and something still waits for that person.
    static func applies(_ room: Room, items: [Item], isHost: Bool) -> Bool {
        isHost && !room.hasGuest && room.sortEnabled && items.contains { SortRules.needsInvite($0, room: room) }
    }
}

/// "Change my name": the person's own name, the same in every room they're in and on both phones.
struct MyNameSheet: View {
    let current: String
    @Environment(\.dismiss) private var dismiss
    @Environment(SyncEngine.self) private var sync
    @State private var name = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Space.xl) {
                VStack(alignment: .leading, spacing: Space.s) {
                    SectionLabel("Your first name")
                    TextField("Your name", text: $name, prompt: Text("Your name").foregroundStyle(Color.textSecondary))
                        .textContentType(.givenName)
                        .textFieldStyle(.app)
                        .submitLabel(.done)
                        .onSubmit { if canSave { Task { await save() } } }
                        // The server takes up to 40 characters.
                        .onChange(of: name) { _, new in if new.count > 40 { name = String(new.prefix(40)) } }
                    Text("Changes your name in every room you’re in, for everyone in them.").textRole(.hint)
                }
                if let error { Text(error).textRole(.error) }
                Button { Task { await save() } } label: {
                    if busy { ProgressView() } else { Text("Save name") }
                }
                .buttonStyle(.app)
                .disabled(!canSave)
            }
            .padding(Space.page)
            .fittedSheet(extra: sheetNavBarHeight)
            .appNavigation("Your name")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear { name = current }
        }
    }

    /// Not empty (spaces don't count), and different from the current name.
    private var canSave: Bool { !name.trimmed.isEmpty && name.trimmed != current && !busy }

    private func save() async {
        busy = true
        defer { busy = false }
        do {
            try await sync.setMyName(name)
            dismiss()
        } catch {
            self.error = SyncError.isOffline(error) ? "You’re offline. Change your name once you’re back online."
                                                     : SyncError.describe(error)
        }
    }
}

/// Name the second person, and say whose things are in the room so owners are set in one go.
struct AddGuestSheet: View {
    let room: Room
    let items: [Item]
    var onSaved: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(SyncEngine.self) private var sync
    @State private var name = ""
    @State private var things: Things = .theirs

    enum Things: String, CaseIterable { case theirs = "Theirs", mine = "Mine", mixed = "Mixed" }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Space.xl) {
                VStack(alignment: .leading, spacing: Space.s) {
                    SectionLabel("Their first name")
                    TextField("For example, Alex", text: $name, prompt: Text("For example, Alex").foregroundStyle(Color.textSecondary)).textContentType(.givenName).textFieldStyle(.app)
                }
                if !room.hasGuest {
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel("Whose things are in this room?")
                        ChipPicker(options: Things.allCases.map { .init(value: $0, title: $0.rawValue) }, selection: $things)
                    }
                }
                Button(name.trimmed.isEmpty ? "Add person" : "Add \(name.trimmed)", action: save)
                    .buttonStyle(.app)
                    .disabled(name.trimmed.isEmpty)
            }
            .padding(Space.page)
            .fittedSheet(extra: sheetNavBarHeight)
            .appNavigation(room.hasGuest ? "Change their name" : "Invite someone")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear {
                name = room.guestName ?? ""
                // Things already tagged "Someone else’s" while setting up: keep everyone's tags.
                if items.contains(where: { $0.owner == .guest }) { things = .mixed }
            }
        }
    }

    private func save() {
        let first = !room.hasGuest
        room.guestName = name.trimmed
        sync.save(room)
        if first {
            // Like the prototype: "Theirs" hands every undecided thing to them; otherwise unowned things become yours.
            for item in items where item.owner == .unassigned || (things == .theirs && !item.isDecided && item.owner == .host) {
                item.owner = things == .theirs ? .guest : .host
                sync.save(item)
            }
        }
        dismiss()
        if first { onSaved?() }
    }
}

/// The invite: the room code and a message to send any way you like.
struct InviteSheet: View {
    let room: Room
    let items: [Item]
    @Environment(\.dismiss) private var dismiss
    @Environment(SyncEngine.self) private var sync
    @State private var message = ""
    @State private var copied = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.l) {
                    Text("Send \(room.name(of: .guest)) this message any way you like. They open Shared Space, tap I’m invited, and type the code in.")
                        .textRole(.secondary)
                    VStack(spacing: Space.xs) {
                        Text("Room code").textRole(.secondary)
                        Text(room.code).font(.code).kerning(Tracking.code).textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity)
                    .card(padding: Space.m)
                    .accessibilityElement(children: .combine)
                    VStack(alignment: .leading, spacing: Space.s) {
                        SectionLabel("Message")
                        TextField("Message", text: $message, prompt: Text("Message").foregroundStyle(Color.textSecondary), axis: .vertical)
                            .lineLimit(4...10)
                            .textFieldStyle(.appArea)
                    }
                    // Side by side while both labels fit on one line; stacked at larger text sizes.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: Space.m) { sendButton; copyButton }
                        VStack(spacing: Space.s) { sendButton; copyButton }
                    }
                    Text("Sent it to the wrong person? You can get a new code anytime from People.").textRole(.hint)
                }
                .padding(Space.page)
            }
            .appSheet()
            .appNavigation("Invite \(room.name(of: .guest))")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear { if message.isEmpty { message = defaultMessage } }
        }
    }

    private var sendButton: some View {
        ShareLink(item: message) { Label("Send", systemImage: "paperplane").lineLimit(1) }
            .buttonStyle(.app)
            .simultaneousGesture(TapGesture().onEnded { markInvited() })
    }

    private var copyButton: some View {
        Button {
            UIPasteboard.general.string = message
            copied = true
            markInvited()
        } label: { Label(copied ? "Copied" : "Copy message", systemImage: "doc.on.doc").lineLimit(1) }
            .buttonStyle(.app(.neutral))
    }

    private func markInvited() {
        room.invitedAt = .now
        sync.save(room)
    }

    private var defaultMessage: String {
        let theirs = SortRules.items(items, belongingTo: .guest).count
        // The room's own name, in quotes, so any name reads correctly ("Alex's old room", "MHCI").
        let name = "“\(room.name)”"
        let use = room.futureUse.lowercased()
        let article = "aeiou".contains(use.prefix(1)) ? "an" : "a"
        let doing = room.futureUse.isEmpty || room.futureUse == "Still deciding"
            ? "I’m sorting out \(name)" : "I’m turning \(name) into \(article) \(use)"
        let ask = theirs > 0
            ? " and \(theirs) of your things \(theirs == 1 ? "is" : "are") still in it. Can you tell me what you’d like done with \(theirs == 1 ? "it" : "them")?"
            : ". Can you help me decide what happens to what’s in it?"
        return """
        Hi \(room.name(of: .guest)), \(doing)\(ask)
        \(Backend.joinURL(code: room.code).absoluteString)
        Or open Shared Space and enter code \(room.code).
        """
    }
}
