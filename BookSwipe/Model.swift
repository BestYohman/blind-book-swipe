import SwiftUI
import UIKit

enum SwipeAction: String {
    case keep
    case delete
}

/// The app's state: the sign-in, and the books still to go through (the first one is on screen).
/// Swipes are sent to the PC one after another, in order; the next book shows at once without waiting.
@MainActor
final class Model: ObservableObject {
    @Published var signedIn: Bool
    @Published var server: String
    @Published var username: String
    @Published var queue: [Book] = []
    @Published var left = 0
    @Published var total = 0
    @Published var last: LastSwipe?
    @Published var canUndo = false
    @Published var loaded = false
    @Published var busy = false
    @Published var error: String?
    /// Moves VoiceOver back to the book after a change (the view watches this).
    @Published var focusBook = 0

    private var token: String?
    private var chain: Task<Void, Never>?
    /// Books swiped here that the PC hasn't confirmed yet: never shown again while they're on their way.
    private var pending = Set<Int>()

    init() {
        let d = UserDefaults.standard
        server = d.string(forKey: "server") ?? ""
        username = d.string(forKey: "username") ?? ""
        token = Keychain.get("token")
        signedIn = token != nil && !(d.string(forKey: "server") ?? "").isEmpty
    }

    var current: Book? { queue.first }

    private var api: API? {
        guard let base = API.makeBase(server) else { return nil }
        return API(base: base, token: token)
    }

    // MARK: signing in and out

    func signIn(password: String) async {
        error = nil
        guard let base = API.makeBase(server) else {
            show(APIError.badAddress.localizedDescription)
            return
        }
        busy = true
        defer { busy = false }
        do {
            let a = try await API(base: base, token: nil).call("POST", "/api/app/login",
                                                              body: ["username": username, "password": password])
            guard let t = a.token else { throw APIError.server(a.message ?? "Sign-in didn't work.") }
            token = t
            Keychain.set("token", t)
            server = base.absoluteString
            UserDefaults.standard.set(server, forKey: "server")
            UserDefaults.standard.set(username, forKey: "username")
            loaded = false
            queue = []
            signedIn = true
            announce("Signed in.")
        } catch {
            show(error.localizedDescription)
        }
    }

    func signOut() {
        if let api = api {
            Task { _ = try? await api.call("POST", "/api/app/logout", body: [:]) }
        }
        token = nil
        Keychain.set("token", nil)
        queue = []
        pending = []
        loaded = false
        signedIn = false
        announce("Signed out.")
    }

    // MARK: the books

    /// Gets the books again from the PC (on opening, coming back to the app, or Refresh).
    func refresh(first: Bool = false) {
        enqueue { [weak self] in
            guard let self = self, let api = self.api else { return }
            do {
                let a = try await api.call("GET", "/api/app/books?count=15")
                self.apply(a)
                self.error = nil
                if first {
                    var text = ""
                    if let l = a.last {
                        text = "Carrying on after \(l.title). "
                    }
                    if let b = self.current {
                        text += "\(self.left) books left. \(self.spoken(b))"
                    } else {
                        text += "There are no more books to go through."
                    }
                    self.announce(text)
                    self.focusBook += 1
                }
            } catch {
                self.handle(error)
            }
        }
    }

    func swipe(_ action: SwipeAction) {
        guard let b = current else { return }
        // a book in a series: the swipe is for the whole series, so its other books leave the list too
        let sameSeries: (Book) -> Bool = { x in
            guard let s = b.series, let xs = x.series else { return false }
            return xs.lowercased() == s.lowercased() && x.author.lowercased() == b.author.lowercased()
        }
        let gone = queue.filter { $0.id == b.id || sameSeries($0) }
        let goneIds = Set(gone.map { $0.id })
        queue.removeAll { goneIds.contains($0.id) }
        pending.formUnion(goneIds)
        let count = max(b.seriesCount ?? 1, 1)
        left = max(0, left - count)
        canUndo = true
        error = nil
        UIImpactFeedbackGenerator(style: action == .keep ? .light : .heavy).impactOccurred()
        var done = action == .keep ? "Kept." : "Deleted."
        if count > 1 {
            done = (action == .keep ? "Kept" : "Deleted") + " the whole series, \(count) books."
        }
        if let next = current {
            announce("\(done) \(spoken(next))")
        } else {
            announce("\(done) That was the last book in this list.")
        }
        focusBook += 1
        enqueue { [weak self] in
            guard let self = self, let api = self.api else { return }
            do {
                let a = try await api.call("POST", "/api/app/swipe", body: ["id": b.id, "action": action.rawValue])
                self.pending.subtract(goneIds)
                if a.ok == false, let m = a.message {
                    self.show(m)
                }
                self.apply(a)
            } catch {
                self.pending.subtract(goneIds)
                self.handle(error)
                // the PC didn't take it: get the list again, so the books come back
                if let again = try? await api.call("GET", "/api/app/books?count=15") {
                    self.apply(again)
                }
            }
        }
    }

    func undo() {
        error = nil
        enqueue { [weak self] in
            guard let self = self, let api = self.api else { return }
            do {
                let a = try await api.call("POST", "/api/app/undo", body: [:])
                self.apply(a)
                var text = a.message ?? "Undone."
                if a.ok != false, let b = self.current {
                    text += " " + self.spoken(b)
                }
                self.announce(text)
                self.focusBook += 1
            } catch {
                self.handle(error)
            }
        }
    }

    func spoken(_ b: Book) -> String {
        var s = "\(b.title), by \(b.author)."
        if let series = b.series {
            s += " " + seriesText(series, b.number) + "."
        }
        s += " " + (b.synopsis ?? "No synopsis was found for this book.")
        return s
    }

    func seriesText(_ series: String, _ number: String?) -> String {
        if let n = number, !n.isEmpty {
            return "\(series), book \(n)"
        }
        return "Series: \(series)"
    }

    // MARK: helpers

    private func apply(_ a: Answer) {
        if let books = a.books {
            queue = books.filter { !pending.contains($0.id) }
        }
        if let l = a.left { left = max(0, l - pending.count) }
        if let t = a.total { total = t }
        last = a.last
        if let u = a.canUndo { canUndo = u || !pending.isEmpty }
        loaded = true
    }

    private func handle(_ error: Error) {
        if let e = error as? APIError, case .signIn(let m) = e {
            token = nil
            Keychain.set("token", nil)
            queue = []
            pending = []
            loaded = false
            signedIn = false
            show(m)
            return
        }
        show(error.localizedDescription)
    }

    private func show(_ text: String) {
        error = text
        announce(text)
    }

    /// Runs the jobs for the PC one at a time, in the order they were asked for.
    private func enqueue(_ job: @escaping @MainActor () async -> Void) {
        let previous = chain
        chain = Task { @MainActor in
            await previous?.value
            await job()
        }
    }

    func announce(_ text: String) {
        Task { @MainActor in
            // a moment's wait, so a screen change at the same time doesn't cut it off
            try? await Task.sleep(nanoseconds: 300_000_000)
            UIAccessibility.post(notification: .announcement, argument: text)
        }
    }
}
