import Foundation

/// The two tools the model can call when web access is on: `web_search` and `fetch_page`.
/// Plain Foundation, no account and no key. A failure comes back as a short sentence the model can act on.
enum WebTools {
    /// One tool call. `invalid` carries what the model wrote and the message sent back to it.
    enum Call {
        case search(String)
        case fetch(String)
        case invalid(raw: String, message: String)

        /// The tool's name and its query or address, shown while it runs. Nil for a call that can't run.
        var label: (tool: String, detail: String)? {
            switch self {
            case .search(let q): return ("web_search", q)
            case .fetch(let u): return ("fetch_page", u)
            case .invalid: return nil
            }
        }

        /// The call written out as the model's own turn, in exactly the format the system prompt teaches.
        var markup: String {
            guard let (tool, detail) = label else {
                if case .invalid(let raw, _) = self { return "<tool_call>\(raw)</tool_call>" }
                return ""
            }
            let value = (try? JSONSerialization.data(withJSONObject: detail, options: [.fragmentsAllowed, .withoutEscapingSlashes]))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""
            return "<tool_call>{\"name\": \"\(tool)\", \"arguments\": {\"\(tool == "web_search" ? "query" : "url")\": \(value)}}</tool_call>"
        }
    }

    private struct Failure: Error { let message: String; init(_ m: String) { message = m } }
    private struct Found { let title: String, url: String, snippet: String }

    /// A page is handed to the model as at most this much text (including its title, address and links),
    /// unless the context window is too small for that.
    static let pageLimit = 8000
    private static let downloadLimit = 2_000_000
    private static let maxResults = 8
    private static let userAgent = "Mozilla/5.0 (Macintosh) Minimum/1.1"

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.timeoutIntervalForResource = 30
        c.httpAdditionalHeaders = ["User-Agent": userAgent, "Accept-Language": "en-AU,en;q=0.9"]
        return URLSession(configuration: c)
    }()

    // MARK: - Reading the model's call

    /// Reads the text between `<tool_call>` and `</tool_call>`. Accepts the JSON the prompt asks for and the
    /// XML form Qwen's own template uses, and forgives code fences, trailing commas and single quotes.
    static func parse(_ body: String) -> Call {
        let raw = body.trimmed
        let text = raw.replacing(rx("```(?:json)?"), with: "").trimmed
        var name: String?
        var args: [String: String] = [:]

        if let fn = text.matches(rx(#"<function\s*=\s*([^>\s]+)\s*>"#)).first {
            name = fn.groups[1]
            for p in text.matches(rx(#"<parameter\s*=\s*([^>\s]+)\s*>(.*?)</parameter>"#)) { args[p.groups[1]] = p.groups[2].trimmed }
        } else if let obj = jsonObject(in: text) {
            name = (obj["name"] ?? obj["tool"] ?? obj["function"]) as? String
            var given = obj["arguments"] ?? obj["parameters"] ?? obj["args"]
            if let s = given as? String { given = jsonObject(in: s) }
            for source in [given as? [String: Any], obj].compactMap({ $0 }) {
                for (k, v) in source where args[k] == nil { args[k] = (v as? String) ?? "\(v)" }
            }
        } else {
            name = text.matches(rx(#""name"\s*:\s*"([^"]+)""#)).first?.groups[1]
            for m in text.matches(rx(#""(query|url|q)"\s*:\s*"((?:[^"\\]|\\.)*)""#)) { args[m.groups[1]] = m.groups[2] }
        }

        let tool = (name ?? "").lowercased()
        let query = args["query"] ?? args["q"] ?? args["search_query"]
        let address = args["url"] ?? args["link"] ?? args["href"] ?? args["address"]
        if tool.contains("search") || (tool.isEmpty && query != nil) {
            guard let q = query?.trimmed, !q.isEmpty else {
                return .invalid(raw: raw, message: #"web_search needs a query: <tool_call>{"name": "web_search", "arguments": {"query": "..."}}</tool_call>"#)
            }
            return .search(q)
        }
        if ["fetch", "page", "open", "browse", "url"].contains(where: { tool.contains($0) }) || (tool.isEmpty && address != nil) {
            guard let u = address?.trimmed, !u.isEmpty else {
                return .invalid(raw: raw, message: #"fetch_page needs a url: <tool_call>{"name": "fetch_page", "arguments": {"url": "https://..."}}</tool_call>"#)
            }
            return .fetch(u)
        }
        let message = tool.isEmpty ? "That tool call couldn't be read. Use exactly <tool_call>{\"name\": \"web_search\", \"arguments\": {\"query\": \"...\"}}</tool_call>."
                                   : "There is no tool called \"\(name ?? "")\". The tools are web_search and fetch_page."
        return .invalid(raw: raw, message: message)
    }

    /// Web addresses written in a message, at most two. A bare `github.com/owner/repo` counts when it ends
    /// in a well-known domain; the punctuation that ends a sentence is not part of a link, and a closing
    /// bracket is only dropped when the link has no opener for it (so `Swift_(programming_language)` stays whole).
    static func addresses(in text: String) -> [String] {
        let bare = #"(?<![\w@./:-])(?:[a-z0-9-]+\.)+(?:com|org|net|io|dev|app|ai|co|gov|edu|au|uk|nz|ca|us|info|me|tv|wiki)\b(?:/[^\s<>"'`]*)?"#
        var found: [String] = []
        for m in text.matches(rx(#"https?://[^\s<>"'`]+|"# + bare)) {
            var url = m.groups[0]
            while let last = url.last {
                if ".,;:!?".contains(last) { url.removeLast(); continue }
                let opener: [Character: Character] = [")": "(", "]": "[", "}": "{"]
                guard let open = opener[last], url.filter({ $0 == last }).count > url.filter({ $0 == open }).count else { break }
                url.removeLast()
            }
            if !url.contains("://") { url = "https://" + url }
            if !found.contains(url) { found.append(url) }
        }
        return Array(found.prefix(2))
    }

    private static func jsonObject(in text: String) -> [String: Any]? {
        guard let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close else { return nil }
        var s = String(text[open...close])
        func decode(_ s: String) -> [String: Any]? {
            (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any]
        }
        if let o = decode(s) { return o }
        s = s.replacing(rx(#",(\s*[}\]])"#), with: "$1")
        if !s.contains("\"") { s = s.replacingOccurrences(of: "'", with: "\"") }
        return decode(s)
    }

    // MARK: - Running a call

    /// Runs one call and returns the text for the model's `<tool_response>`. Never throws.
    /// `pageChars` caps what a page hands the model; a small context window asks for less than the default.
    static func run(_ call: Call, pageChars: Int = pageLimit) async -> String {
        do {
            switch call {
            case .invalid(_, let message): return message
            case .search(let query): return try await search(query)
            case .fetch(let address): return try await fetch(address, pageChars: pageChars)
            }
        } catch let e as Failure {
            return "Error: \(e.message)"
        } catch {
            if Task.isCancelled { return "Error: stopped." }
            let why = (error as? URLError).map(describe) ?? error.localizedDescription
            return "Error: \(why)"
        }
    }

    private static func describe(_ e: URLError) -> String {
        switch e.code {
        case .timedOut: return "the server took too long to answer."
        case .notConnectedToInternet, .networkConnectionLost: return "this Mac is offline."
        case .cannotFindHost, .dnsLookupFailed: return "that address doesn't exist."
        case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate: return "the site's security certificate isn't valid."
        default: return e.localizedDescription
        }
    }

    // MARK: - web_search

    private struct Provider {
        let url: (String) -> String
        let parse: (String) -> [Found]
    }

    /// DuckDuckGo's HTML page first, then its lite page, then Bing's: none needs a key, and each blocks
    /// automated requests from time to time, so a block moves on to the next one.
    private static let providers: [Provider] = [
        Provider(url: { "https://html.duckduckgo.com/html/?q=\($0.queryEncoded)&kl=au-en" },
                 parse: { parseDuck($0, title: rx(#"<a\b([^>]*\bclass=["'][^"']*\bresult__a\b[^"']*["'][^>]*)>(.*?)</a>"#),
                                       snippet: rx(#"<(?:a|td)\b[^>]*\bclass=["'][^"']*\bresult__snippet\b[^"']*["'][^>]*>(.*?)</(?:a|td)>"#)) }),
        Provider(url: { "https://lite.duckduckgo.com/lite/?q=\($0.queryEncoded)&kl=au-en" },
                 parse: { parseDuck($0, title: rx(#"<a\b([^>]*\bclass=["']result-link["'][^>]*)>(.*?)</a>"#),
                                       snippet: rx(#"<td\b[^>]*\bclass=["']result-snippet["'][^>]*>(.*?)</td>"#)) }),
        Provider(url: { "https://www.bing.com/search?q=\($0.queryEncoded)&setlang=en-AU&cc=AU" }, parse: parseBing),
    ]

    private static func search(_ query: String) async throws -> String {
        var failure: Error?
        for provider in providers {
            do {
                let (data, _, _) = try await download(URL(string: provider.url(query))!, limit: downloadLimit)
                let found = provider.parse(String(decoding: data, as: UTF8.self))
                if !found.isEmpty { return format(found, for: query) }
            } catch {
                if Task.isCancelled { throw CancellationError() }
                failure = error
            }
        }
        if let failure, !(failure is Failure) { throw failure }
        return "No results for \"\(query)\". Try different words."
    }

    private static func format(_ found: [Found], for query: String) -> String {
        let lines = found.prefix(maxResults).enumerated().map { i, f in
            "\(i + 1). \(f.title)\n   \(f.url)" + (f.snippet.isEmpty ? "" : "\n   \(f.snippet.clipped(to: 260))")
        }
        return "Results for \"\(query)\":\n" + lines.joined(separator: "\n")
    }

    private static func parseDuck(_ html: String, title: NSRegularExpression, snippet: NSRegularExpression) -> [Found] {
        let titles = html.matches(title)
        let snippets = html.matches(snippet)
        return titles.enumerated().compactMap { i, t in
            guard let url = duckAddress(attribute("href", in: t.groups[1])) else { return nil }
            let end = i + 1 < titles.count ? titles[i + 1].location : Int.max
            let s = snippets.first { $0.location > t.location && $0.location < end }
            return Found(title: plain(t.groups[2]), url: url, snippet: plain(s?.groups[1] ?? ""))
        }
    }

    /// DuckDuckGo wraps every result in a redirect; the real address is its `uddg` parameter.
    private static func duckAddress(_ href: String) -> String? {
        var h = unescape(href)
        if h.hasPrefix("//") { h = "https:" + h }
        guard let c = URLComponents(string: h), let host = c.host else { return nil }
        if host.hasSuffix("duckduckgo.com") {
            guard c.path == "/l/", let target = c.queryItems?.first(where: { $0.name == "uddg" })?.value else { return nil }
            // A sponsored result is wrapped the same way but leads back to DuckDuckGo's own ad redirect.
            return URLComponents(string: target)?.host?.hasSuffix("duckduckgo.com") == false ? target : nil
        }
        return c.scheme?.hasPrefix("http") == true ? h : nil
    }

    private static func parseBing(_ html: String) -> [Found] {
        html.matches(rx(#"<li class="b_algo"[^>]*>(.*?)</li>"#)).compactMap { block in
            guard let t = block.groups[1].matches(rx(#"<h2[^>]*>\s*<a\b([^>]*)>(.*?)</a>"#)).first else { return nil }
            var url = unescape(attribute("href", in: t.groups[1]))
            // Bing's redirect carries the address as base64 in `u`, after a two-letter prefix.
            if let c = URLComponents(string: url), let u = c.queryItems?.first(where: { $0.name == "u" })?.value, u.hasPrefix("a1") {
                var b64 = String(u.dropFirst(2)).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
                b64 += String(repeating: "=", count: (4 - b64.count % 4) % 4)
                if let d = Data(base64Encoded: b64), let decoded = String(data: d, encoding: .utf8) { url = decoded }
            }
            guard url.hasPrefix("http") else { return nil }
            let snippet = block.groups[1].matches(rx(#"<p\b[^>]*>(.*?)</p>"#)).first?.groups[1] ?? ""
            return Found(title: plain(t.groups[2]), url: url, snippet: plain(snippet))
        }
    }

    // MARK: - fetch_page

    private static func fetch(_ address: String, pageChars: Int) async throws -> String {
        var raw = address.trimmed
        if !raw.contains("://") { raw = "https://" + raw }
        guard let url = URL(string: raw), let host = url.host, ["http", "https"].contains(url.scheme?.lowercased()) else {
            throw Failure("that isn't a web address. Use a full http or https address.")
        }
        guard !(await isLocal(host)) else { throw Failure("that address is on this Mac or its network, so it can't be opened.") }
        try Task.checkCancellation()

        let (data, response, finalURL) = try await download(url, limit: downloadLimit)
        guard response.statusCode < 400 else { throw Failure("the page returned HTTP \(response.statusCode).") }
        let type = (response.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
        guard type.isEmpty || ["text/", "json", "xml", "javascript"].contains(where: { type.contains($0) }) else {
            throw Failure("that isn't a text page (\(type.split(separator: ";").first ?? "unknown type")).")
        }

        let body = decode(data, contentType: type)
        let isHTML = type.contains("html") || type.contains("xml") || (type.isEmpty && body.lowercased().contains("<html"))
        let page = isHTML ? readable(body, base: finalURL) : (title: "", text: body.trimmed, links: [(String, String)]())
        guard page.text.count > 40 else {
            throw Failure("the page has no readable text (it may need JavaScript).")
        }

        let header = (page.title.isEmpty ? "" : "Title: \(page.title)\n") + "URL: \(finalURL.absoluteString)\n\n"
        // Links let the model follow a page onwards; they get a small share of the page budget.
        var links = ""
        for (label, address) in page.links where links.count < min(1100, pageChars / 7) { links += "\n- \(label.clipped(to: 60)): \(address)" }
        if !links.isEmpty { links = "\n\nLinks:" + links }
        let room = max(pageChars - header.count - links.count, pageChars / 8)
        let cut = page.text.count > room
        return header + page.text.clipped(to: room) + (cut ? "\n[The rest of the page was left out.]" : "") + links
    }

    // MARK: - Keeping off this Mac's own network

    /// Whether `host` is, or resolves to, an address on this Mac or its network. A web page can't steer the
    /// model into reading something there, however the address is spelled: numbers like `127.1` or
    /// `2130706433`, a trailing dot, an IPv4 address inside an IPv6 one, or a public name that points at
    /// a private address. The system resolver reads the host, so what it reports is what gets connected to.
    /// A name that changes its answer between this check and the connection is not caught.
    private static func isLocal(_ host: String) async -> Bool {
        let answer = Answer()
        DispatchQueue.global(qos: .userInitiated).async { answer.give(isLocalHost(host)) }
        // Stop doesn't wait for a slow name server: a cancelled check says "refuse", and the caller sees the cancellation.
        return await withTaskCancellationHandler { await answer.wait() } onCancel: { answer.give(true) }
    }

    private static func isLocalHost(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")).trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if h.isEmpty || h == "localhost" || [".local", ".localhost", ".internal", ".lan", ".home.arpa"].contains(where: { h.hasSuffix($0) }) { return true }
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var found: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(h, nil, &hints, &found) == 0, let first = found else {
            // No answer: the download will say the name doesn't exist. A number the resolver refused is not let through.
            return h.allSatisfy { $0.isHexDigit || $0 == "." || $0 == ":" || $0 == "x" }
        }
        defer { freeaddrinfo(first) }
        var next: UnsafeMutablePointer<addrinfo>? = first
        while let entry = next {
            if isPrivate(entry.pointee) { return true }
            next = entry.pointee.ai_next
        }
        return false
    }

    private static func isPrivate(_ entry: addrinfo) -> Bool {
        guard let sa = entry.ai_addr else { return true }
        switch Int32(sa.pointee.sa_family) {
        case AF_INET:
            let a = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            return isPrivateV4(a)
        case AF_INET6:
            let b = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { withUnsafeBytes(of: $0.pointee.sin6_addr) { Array($0) } }
            let embedded = b[12...15].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xff && b[11] == 0xff { return isPrivateV4(embedded) }       // ::ffff:a.b.c.d
            if b[0..<12].allSatisfy({ $0 == 0 }) { return true }                                                           // ::, ::1, ::a.b.c.d
            if b[0] == 0x00, b[1] == 0x64, b[2] == 0xff, b[3] == 0x9b, b[4..<12].allSatisfy({ $0 == 0 }) { return isPrivateV4(embedded) }   // 64:ff9b::/96
            if b[0] == 0x20, b[1] == 0x02 { return isPrivateV4(b[2...5].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }) }     // 6to4
            return (b[0] == 0xfe && b[1] & 0xc0 != 0) || b[0] & 0xfe == 0xfc || b[0] == 0xff                              // fe80::/10, fec0::/10, fc00::/7, multicast
        default:
            return true
        }
    }

    /// This host, private ranges, link-local, carrier-grade NAT (which includes Tailscale), benchmarking, multicast and reserved.
    private static func isPrivateV4(_ a: UInt32) -> Bool {
        let (p, q) = (a >> 24, (a >> 16) & 0xff)
        return p == 0 || p == 10 || p == 127 || p >= 224
            || (p == 100 && q & 0xc0 == 64) || (p == 169 && q == 254) || (p == 172 && (16...31).contains(q))
            || (p == 192 && (q == 168 || (q == 0 && (a >> 8) & 0xff == 0))) || (p == 198 && (q == 18 || q == 19))
    }

    /// A yes or no that one side waits for and the other gives, from any thread, once.
    private final class Answer: @unchecked Sendable {
        private let lock = NSLock()
        private var value: Bool?
        private var waiting: CheckedContinuation<Bool, Never>?

        func give(_ v: Bool) {
            lock.lock()
            guard value == nil else { lock.unlock(); return }
            value = v
            let c = waiting
            waiting = nil
            lock.unlock()
            c?.resume(returning: v)
        }

        func wait() async -> Bool {
            await withCheckedContinuation { c in
                lock.lock()
                if let v = value { lock.unlock(); c.resume(returning: v) } else { waiting = c; lock.unlock() }
            }
        }
    }

    /// Follows a redirect only to an address that passes the same check as the first one.
    private final class RedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var _refused = false
        var refused: Bool { lock.lock(); defer { lock.unlock() }; return _refused }
        private func refuse() { lock.lock(); _refused = true; lock.unlock() }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            if let host = request.url?.host, !(await WebTools.isLocal(host)) { return request }
            refuse()
            return nil
        }
    }

    // MARK: - Downloading and decoding

    /// Reads at most `limit` bytes. Cancelling the surrounding task stops the transfer.
    private static func download(_ url: URL, limit: Int) async throws -> (Data, HTTPURLResponse, URL) {
        var request = URLRequest(url: url)
        request.setValue("text/html,application/xhtml+xml,text/plain,application/json;q=0.9,*/*;q=0.5", forHTTPHeaderField: "Accept")
        let redirects = RedirectGuard()
        let (bytes, response) = try await session.bytes(for: request, delegate: redirects)
        if redirects.refused { throw Failure("that page sends you on to an address on this Mac or its network, so it can't be opened.") }
        guard let http = response as? HTTPURLResponse else { throw Failure("the server sent no reply.") }
        var data = Data()
        for try await byte in bytes {
            data.append(byte)
            if data.count >= limit { break }
        }
        return (data, http, http.url ?? url)
    }

    private static func decode(_ data: Data, contentType: String) -> String {
        var encoding = String.Encoding.utf8
        let head = String(decoding: data.prefix(2048), as: UTF8.self)
        let charset = rx(#"charset\s*=\s*["']?([A-Za-z0-9_\-]+)"#)
        if let name = contentType.matches(charset).first?.groups[1] ?? head.matches(charset).first?.groups[1] {
            let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            if cf != kCFStringEncodingInvalidId { encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf)) }
        }
        // A page cut at the download limit may end inside a character; the lossy fallback keeps the rest.
        return String(data: data, encoding: encoding) ?? String(decoding: data, as: UTF8.self)
    }

    // MARK: - HTML to text

    private static func readable(_ html: String, base: URL) -> (title: String, text: String, links: [(String, String)]) {
        let title = plain(html.matches(rx(#"<title[^>]*>(.*?)</title>"#)).first?.groups[1] ?? "")
        var body = html.replacing(rx("<!--.*?-->"), with: "")
            .replacing(rx(#"<(script|style|noscript|svg|template|head|nav|iframe)\b.*?</\1\s*>"#), with: "")
        // A page's own <main> or <article> is its content; the rest is menus and footers.
        for tag in ["main", "article"] {
            if let m = body.matches(rx("<\(tag)\\b.*?</\(tag)\\s*>")).first, m.groups[0].count > 1500 { body = m.groups[0]; break }
        }

        var links: [(String, String)] = []
        var seen = Set<String>()
        for a in body.matches(rx(#"<a\b[^>]*?\bhref\s*=\s*["']([^"'#][^"']*)["'][^>]*>(.*?)</a>"#)) where links.count < 15 {
            let label = plain(a.groups[2])
            guard label.count >= 3, let u = URL(string: unescape(a.groups[1]), relativeTo: base)?.absoluteURL,
                  ["http", "https"].contains(u.scheme ?? ""), seen.insert(u.absoluteString).inserted else { continue }
            links.append((label, u.absoluteString))
        }

        let text = body.replacing(rx(#"<li\b[^>]*>"#), with: "\n- ")
            .replacing(rx(#"</t[dh]\s*>"#), with: " | ")
            .replacing(rx(#"</?(p|div|br|tr|h[1-6]|section|article|header|footer|table|ul|ol|pre|blockquote|hr|dt|dd|figure|figcaption|form|main|aside)\b[^>]*>"#), with: "\n")
        let lines = unescape(text.replacing(rx("<[^>]+>"), with: ""))
            .components(separatedBy: .newlines)
            .map { $0.replacing(rx(#"[\s\u00A0]+"#), with: " ").trimmed.replacing(rx(#"(\s*\|)+$"#), with: "") }
            .filter { !$0.isEmpty }
        return (title, lines.joined(separator: "\n"), links)
    }

    /// A snippet of markup as one line of plain text.
    private static func plain(_ html: String) -> String {
        unescape(html.replacing(rx("<[^>]+>"), with: "")).replacing(rx(#"[\s\u00A0]+"#), with: " ").trimmed
    }

    private static func attribute(_ name: String, in tag: String) -> String {
        tag.matches(rx("\\b\(name)\\s*=\\s*[\"']([^\"']*)[\"']")).first?.groups[1] ?? ""
    }

    private static let entities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "ndash": "–", "mdash": "—",
        "hellip": "…", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”", "copy": "©", "reg": "®",
        "trade": "™", "bull": "•", "middot": "·", "times": "×", "deg": "°", "euro": "€", "pound": "£",
        "laquo": "«", "raquo": "»", "rarr": "→", "larr": "←", "minus": "−", "plusmn": "±",
    ]

    private static func unescape(_ s: String) -> String {
        guard s.contains("&") else { return s }
        return s.replacing(rx(#"&(#[xX][0-9A-Fa-f]+|#[0-9]+|[A-Za-z][A-Za-z0-9]*);"#)) { g in
            let name = g[1]
            if name.hasPrefix("#") {
                let hex = name.dropFirst().first?.lowercased() == "x"
                if let n = UInt32(name.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10), let u = Unicode.Scalar(n) { return String(Character(u)) }
                return g[0]
            }
            return entities[name] ?? g[0]
        }
    }
}

// MARK: - Small string helpers

private func rx(_ pattern: String) -> NSRegularExpression {
    // Patterns are literals in this file; a typo should fail on first use, not be silently skipped.
    try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators])
}

private struct Match {
    let location: Int
    /// Group 0 is the whole match; a group that didn't take part is empty.
    let groups: [String]
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    var queryEncoded: String {
        addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? self
    }

    func clipped(to n: Int) -> String { count <= n ? self : String(prefix(n - 1)) + "…" }

    func matches(_ re: NSRegularExpression) -> [Match] {
        let ns = self as NSString
        return re.matches(in: self, range: NSRange(location: 0, length: ns.length)).map { m in
            Match(location: m.range.location, groups: (0..<m.numberOfRanges).map { i in
                m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i))
            })
        }
    }

    func replacing(_ re: NSRegularExpression, with template: String) -> String {
        re.stringByReplacingMatches(in: self, range: NSRange(location: 0, length: (self as NSString).length), withTemplate: template)
    }

    func replacing(_ re: NSRegularExpression, using transform: ([String]) -> String) -> String {
        let ns = self as NSString
        var out = ""
        var last = 0
        for m in re.matches(in: self, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            out += transform((0..<m.numberOfRanges).map { i in
                m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i))
            })
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }
}
