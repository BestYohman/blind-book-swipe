import Foundation

// Talks to the audiobook helper page on the PC (abs_helper.py, port 8770) through its app requests (/api/app/...).
// The app signs in with the helper's username and password once; after that it sends a token, never the password.

struct Book: Codable, Identifiable, Equatable {
    let id: Int
    let title: String
    let author: String
    let series: String?
    let number: String?
    let synopsis: String?
    let source: String?
    let copies: Int
    let onAudiobookshelf: Bool
    /// how many books of this book's series are on the list (a swipe is for the whole series)
    let seriesCount: Int?
}

struct LastSwipe: Codable, Equatable {
    let title: String
    let author: String
    let action: String
    let when: String
}

/// Every answer from the PC has this shape (only the parts that apply are filled in).
struct Answer: Codable {
    let ok: Bool?
    let message: String?
    let books: [Book]?
    let left: Int?
    let total: Int?
    let last: LastSwipe?
    let canUndo: Bool?
    let token: String?
    let user: String?
}

enum APIError: LocalizedError {
    case signIn(String)
    case server(String)
    case network(String)
    case badAddress

    var errorDescription: String? {
        switch self {
        case .signIn(let m): return m
        case .server(let m): return m
        case .network(let why): return "Couldn't reach the book server: \(why)"
        case .badAddress: return "The server address doesn't look right. It should be like http://example.com:8770."
        }
    }
}

struct API {
    let base: URL
    let token: String?

    /// No cookies and no caching: every answer is fresh from the PC.
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        // longer than the PC waits for a delete to finish (90 seconds), so the app never gives up first
        c.timeoutIntervalForRequest = 100
        c.timeoutIntervalForResource = 120
        c.httpShouldSetCookies = false
        c.httpCookieAcceptPolicy = .never
        c.httpCookieStorage = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    /// The typed address made into a URL: http:// is added when it's left out, and a slash at the end is removed.
    static func makeBase(_ typed: String) -> URL? {
        var s = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { return nil }
        let lower = s.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") { s = "http://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        guard let u = URL(string: s), let host = u.host, !host.isEmpty else { return nil }
        return u
    }

    func call(_ method: String, _ path: String, body: [String: Any]? = nil) async throws -> Answer {
        guard let url = URL(string: base.absoluteString + path) else { throw APIError.badAddress }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.httpShouldHandleCookies = false
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = token {
            r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        }
        if let body = body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let result: (Data, URLResponse)
        do {
            result = try await API.session.data(for: r)
        } catch let e as URLError where e.code == .timedOut {
            throw APIError.network("it took too long to answer. Try again in a minute.")
        } catch {
            throw APIError.network(error.localizedDescription)
        }
        let code = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        let answer = try? JSONDecoder().decode(Answer.self, from: result.0)
        if code == 401 {
            throw APIError.signIn(answer?.message ?? "Please sign in again.")
        }
        guard let a = answer else {
            throw APIError.server("The server's answer couldn't be read (code \(code)). Check the server address.")
        }
        // 409: the book was already deleted (maybe on the website). The answer still has the next books.
        if code >= 400 && code != 409 {
            throw APIError.server(a.message ?? "Something went wrong (code \(code)).")
        }
        return a
    }
}
