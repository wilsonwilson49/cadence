import SwiftUI

/// Notes in Google Docs. Cadence's server does the syncing (web/server/notedocs.js) with the Google account connected on the
/// website; this asks for it after edits and while Notes is open, and shows what it says. Used by the Mac and the iPhone.
@MainActor
final class NoteDocs: ObservableObject {
    struct Link: Codable, Equatable {
        /// "on", "off" (kept in Cadence only) or "gone" (the doc was deleted in Drive).
        var state = "on"
        var url: String?
        /// What the doc has that a note can't show, e.g. "a table".
        var kept: [String]?
        var error: String?
        var at: Double?
    }
    struct Status: Codable, Equatable {
        var configured: Bool?
        var granted: Bool?
        var on: Bool?
        /// Turned on, but Google ended the connection.
        var lost: Bool?
        var error: String?
        var folder: String?
        var notes: [String: Link]?
        // Only in the answer to a sync:
        var more: Bool?
        var busy: Bool?
        var wait: Double?
    }

    @Published private(set) var status = Status()
    @Published var problem: String?
    private let sync: SyncService
    private var ids: Set<String> = [], check = false
    private var run: Task<Void, Never>?, soonTask: Task<Void, Never>?
    private var firstEdit: Date?, holdUntil = Date.distantPast, checked = Date.distantPast

    static let website = URL(string: "https://cadenceplanner.vercel.app/app/notes")!

    init(sync: SyncService) { self.sync = sync }

    var on: Bool { status.on == true }
    func link(_ id: UUID) -> Link? { status.notes?[id.uuidString] }

    // MARK: Settings

    func refresh() async {
        guard sync.isSignedIn else { status = Status(); return }
        if let s = try? await call("GET", "/api/google/docs", nil) { set(s) }
    }
    func turn(on: Bool) async { await act { try await self.call("POST", "/api/google/docs", ["on": on]) }; if self.on { request(check: true) } }
    func set(_ id: UUID, on: Bool) async { await act { try await self.call("POST", "/api/google/docs/note", ["id": id.uuidString, "on": on]) }; if on { request(ids: [id.uuidString]) } }
    private func act(_ f: () async throws -> Status) async {
        problem = nil
        do { set(try await f()) } catch { problem = error.localizedDescription }
    }
    private func set(_ s: Status) { var s = s; s.more = nil; s.busy = nil; s.wait = nil; if s != status { status = s } }
    private func call(_ method: String, _ path: String, _ body: Any?) async throws -> Status {
        let json = try await sync.apiCall(method, path, body: body)
        return try JSONDecoder().decode(Status.self, from: JSONSerialization.data(withJSONObject: json))
    }

    // MARK: Syncing

    /// A few seconds after an edit, or every 12 seconds while you keep typing.
    func edited(_ id: UUID) {
        guard on else { return }
        ids.insert(id.uuidString)
        let first = firstEdit ?? Date()
        firstEdit = first
        soonTask?.cancel()
        let wait = min(3, max(0, 12 - Date().timeIntervalSince(first)))
        soonTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled else { return }
            firstEdit = nil
            request()
        }
    }

    /// Notes is on screen: twice a minute, look for edits made in Google Docs (or whether it was turned on somewhere else).
    func watch() async {
        await refresh()
        while !Task.isCancelled {
            if Date().timeIntervalSince(checked) > 25 {
                if on { request(check: true) } else if sync.isSignedIn { checked = Date(); await refresh(); if on { request(check: true) } }
            }
            try? await Task.sleep(nanoseconds: 10_000_000_000)
        }
    }

    private func request(ids more: [String] = [], check c: Bool = false) {
        guard on, sync.isSignedIn else { return }
        ids.formUnion(more)
        if c { check = true; checked = Date() }
        guard run == nil else { return }
        run = Task { await loop(); run = nil }
    }
    private func loop() async {
        var busy = 0
        while (!ids.isEmpty || check) && on && Date() > holdUntil {
            let mine = ids, checking = check
            ids = []; check = false
            func again() { ids.formUnion(mine); check = check || checking }
            await sync.syncAndWait()   // our edits first
            guard let r = try? await call("POST", "/api/google/docs/sync", ["ids": Array(mine), "check": checking]) else {
                again(); holdUntil = Date().addingTimeInterval(20); return
            }
            set(r)
            if let w = r.wait { again(); holdUntil = Date().addingTimeInterval(w); return }
            if r.busy == true {
                again(); busy += 1
                if busy > 8 { return }
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                continue
            }
            if r.more == true { check = true }
            await sync.syncAndWait()   // what came from Google
        }
    }

    #if DEBUG
    /// Screenshots: pretends to be connected.
    func pretend(_ s: Status) { status = s }
    #endif
}

/// Under a note's title: its Google Doc, and anything worth knowing about it.
struct NoteDocLine: View {
    @EnvironmentObject private var docs: NoteDocs
    let note: Note

    var body: some View {
        if docs.on {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 10) {
                    if let x = docs.link(note.id) {
                        switch x.state {
                        case "off":
                            Text("Kept in Ostinary only.")
                            Button("Sync with Google Docs") { Task { await docs.set(note.id, on: true) } }.foregroundStyle(Theme.accent)
                        case "gone":
                            Text("Its Google Doc was deleted in Drive. The note is still here.")
                            Button("Make a new one") { Task { await docs.set(note.id, on: true) } }.foregroundStyle(Theme.accent)
                        default:
                            if let u = x.url.flatMap(URL.init(string:)) { Link("Open in Google Docs", destination: u).foregroundStyle(Theme.accent) }
                            Button("Keep in Ostinary only") { Task { await docs.set(note.id, on: false) } }.foregroundStyle(Theme.accent)
                        }
                    } else {
                        Text((note.title + note.body).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "A Google Doc is made once you write something." : "Making a Google Doc…")
                    }
                }
                .buttonStyle(.borderless).tint(Theme.accent)
                if let x = docs.link(note.id), x.state == "on" {
                    if let e = x.error { Text(e).foregroundStyle(.orange) }
                    if let k = x.kept, !k.isEmpty { Text("Only shown in Google Docs: \(k.joined(separator: ", ")).") }
                }
            }
            .font(.app(.caption)).foregroundStyle(.secondary)
        }
    }
}

/// Above the notes when something is wrong with the connection.
struct NoteDocsProblem: View {
    @EnvironmentObject private var docs: NoteDocs
    var body: some View {
        if docs.status.lost == true {
            HStack(spacing: 10) {
                Label("Google ended the connection, so notes aren’t syncing with Google Docs right now. Your notes are safe in Ostinary.", systemImage: "exclamationmark.triangle")
                Link("Connect again on the website", destination: NoteDocs.website)
            }
            .font(.app(.caption)).foregroundStyle(.secondary)
        } else if let m = docs.problem ?? docs.status.error {
            Label(m, systemImage: "exclamationmark.triangle").font(.app(.caption)).foregroundStyle(.secondary)
        }
    }
}

/// "Sync with Google Docs": turns it on here if Google already allowed it, otherwise on the website, where Google asks.
struct NoteDocsButton: View {
    @EnvironmentObject private var docs: NoteDocs
    @Environment(\.openURL) private var openURL
    @State private var asking = false
    var body: some View {
        if docs.status.configured == true && docs.status.lost != true {
            Group {
                if docs.on {
                    Menu {
                        if let f = docs.status.folder.flatMap(URL.init(string:)) { Button("Open the Folder in Google Drive") { openURL(f) } }
                        Button("Stop Syncing…") { asking = true }
                    } label: { Label("Google Docs", systemImage: "arrow.triangle.2.circlepath") }
                    .fixedSize()
                } else {
                    Button { asking = true } label: { Label("Sync with Google Docs", systemImage: "arrow.triangle.2.circlepath") }
                }
            }
                .alert(docs.on ? "Stop syncing notes with Google Docs?" : "Sync notes with Google Docs?", isPresented: $asking) {
                    Button("Cancel", role: .cancel) {}
                    if docs.on { Button("Stop syncing") { Task { await docs.turn(on: false) } } }
                    else if docs.status.granted == true { Button("Turn on") { Task { await docs.turn(on: true) } } }
                    else { Button("Open the website") { openURL(NoteDocs.website) } }
                } message: {
                    if docs.on { Text("Your notes stay in Ostinary and the docs stay in your Drive, but they no longer follow each other.") }
                    else {
                        Text("Every note gets a Google Doc in an “Ostinary Notes” folder in your Drive, and edits on either side show up on the other. You can keep single notes in Ostinary only."
                             + (docs.status.granted == true ? "" : " You connect it once on the website: click “Sync with Google Docs” on the Notes page there. Ostinary can only open the files it makes itself."))
                    }
                }
        }
    }
}
