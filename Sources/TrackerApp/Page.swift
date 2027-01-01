import TrackerCore
import WebKit

enum PageMessage {
    /// The part of the page that the panel has to show, from the page's top left. Nil is all of it.
    case room(CGRect?)
    case hot([CGRect])
    case typing(Bool)
    case tuck(Bool)
    case place(Place?)
    case open(String, withPage: Bool, reopen: Bool, action: Int)
    case answer(String, ask: String, target: String?, text: String, action: Int)
    case delete([String], asked: Set<String>, mayClose: Set<String>, action: Int)
    case undo(action: Int)
    /// What a right-click was on, or nil when its menu should close.
    case menu(String?)
    /// How many shortcuts the open card has, and the page's own number for that card.
    case keys(count: Int, card: Int)
}

/// Whether a card may open by itself. `later` keeps what is new until the quiet moment is over.
enum When: String, Encodable { case now, later, never }

/// The web page that draws the row, and the messages both ways.
@MainActor
final class Page: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    let view: WKWebView
    var onMessage: (PageMessage) -> Void = { _ in }
    var onCrash: () -> Void = {}
    private(set) var isLoaded = false
    private var state: PageState?
    private var tucked = false
    private var held = false
    private var place: Place?

    init(pictures: URL) {
        guard let web = Bundle.main.url(forResource: "Web", withExtension: nil) else {
            fatalError("Web is missing from the app. Build it with scripts/bundle.sh.")
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(PageFiles(web: web, pictures: pictures), forURLScheme: "tracker")
        view = FirstClickWebView(frame: .zero, configuration: configuration)
        super.init()
        view.configuration.userContentController.add(self, name: "tracker")
        view.navigationDelegate = self
        // WebKit has no public way to leave the page's background clear on the Mac.
        view.setValue(false, forKey: "drawsBackground")
    }

    func load() {
        view.load(URLRequest(url: URL(string: "tracker://app/row.html")!))
    }

    func show(_ state: PageState) {
        guard state != self.state else { return }
        self.state = state
        draw()
    }

    func tuck(_ on: Bool) {
        tucked = on
        draw()
    }

    func hang(at place: Place?) {
        self.place = place
        draw()
    }

    /// Open is unavailable while an action runs.
    func hold(_ on: Bool) {
        held = on
        draw()
    }

    private func draw() {
        guard isLoaded, let spot = try? JSONEncoder().encode(place) else { return }
        view.evaluateJavaScript("tracker.tuck(\(tucked)); tracker.hold(\(held)); tracker.place(\(String(decoding: spot, as: UTF8.self)))")
        guard let state, let json = try? JSONEncoder().encode(state) else { return }
        view.evaluateJavaScript("tracker.update(\(String(decoding: json, as: UTF8.self)))")
    }

    func pointer(at point: CGPoint) {
        view.evaluateJavaScript("tracker.pointer(\(point.x), \(point.y))")
    }

    func pointerLeft() {
        view.evaluateJavaScript("tracker.leave()")
    }

    /// Comes with every move while the button is down, after a press in the panel.
    func drag(to point: CGPoint) {
        view.evaluateJavaScript("tracker.drag(\(point.x), \(point.y))")
    }

    func drop() {
        view.evaluateJavaScript("tracker.drop()")
    }

    func stopTyping() {
        view.evaluateJavaScript("tracker.stopTyping()")
    }

    /// `action` is the page's own number for it. `message` says what went wrong, or is nil when it worked.
    func actionEnded(_ action: Int, message: String?) {
        guard let json = try? JSONEncoder().encode(message) else { return }
        view.evaluateJavaScript("tracker.actionEnded(\(action), \(String(decoding: json, as: UTF8.self)))")
    }

    /// `notes` says for each session that is back why it wasn't deleted.
    func deleteEnded(_ action: Int, notes: [String: String]) {
        guard let json = try? JSONEncoder().encode(notes) else { return }
        view.evaluateJavaScript("tracker.deleteEnded(\(action), \(String(decoding: json, as: UTF8.self)))")
    }

    func menuEnded(isChosen: Bool) {
        view.evaluateJavaScript("tracker.menuEnded(\(isChosen))")
    }

    /// `fresh` are the sessions that ask something new, longest wait first, and `seen` the ones he has in front of him.
    func announce(fresh: [String], seen: Set<String>, when: When) {
        struct News: Encodable {
            let fresh: [String], seen: Set<String>, when: When
        }
        guard isLoaded, let json = try? JSONEncoder().encode(News(fresh: fresh, seen: seen, when: when)) else { return }
        view.evaluateJavaScript("tracker.announce(\(String(decoding: json, as: UTF8.self)))")
    }

    /// `card` is the number that came with `keys`.
    func press(_ n: Int, card: Int) {
        view.evaluateJavaScript("tracker.press(\(n), \(card))")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoaded = true
        draw()
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url?.absoluteString == "tracker://app/row.html" ? .allow : .cancel
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isLoaded = false
        onCrash()
        load()
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "room":
            onMessage(.room(CGRect(body.compactMapValues { $0 as? Double })))
        case "hot":
            onMessage(.hot((body["rects"] as? [[String: Double]] ?? []).compactMap(CGRect.init)))
        case "typing":
            onMessage(.typing(body["on"] as? Bool ?? false))
        case "tuck":
            onMessage(.tuck(body["on"] as? Bool ?? false))
        case "place":
            // Kept here too, or the next `draw` would send the one before it.
            place = if let corner = body["corner"] as? String, let x = body["x"] as? Double, let y = body["y"] as? Double {
                Place(corner: corner, x: x, y: y)
            } else { nil }
            onMessage(.place(place))
        case "open":
            guard let id = body["id"] as? String, let action = body["action"] as? Int else { return }
            onMessage(.open(id, withPage: body["page"] as? Bool ?? false, reopen: body["reopen"] as? Bool ?? false, action: action))
        case "answer":
            guard let id = body["id"] as? String, let ask = body["ask"] as? String, let text = body["text"] as? String,
                  let action = body["action"] as? Int else { return }
            onMessage(.answer(id, ask: ask, target: body["target"] as? String, text: text, action: action))
        case "delete":
            guard let ids = body["ids"] as? [String], let asked = body["asked"] as? [String], let action = body["action"] as? Int else { return }
            onMessage(.delete(ids, asked: Set(asked), mayClose: Set(body["close"] as? [String] ?? []), action: action))
        case "undo":
            guard let action = body["action"] as? Int else { return }
            onMessage(.undo(action: action))
        case "menu":
            onMessage(.menu(body["name"] as? String))
        case "keys":
            guard let count = body["count"] as? Int, let card = body["card"] as? Int else { return }
            onMessage(.keys(count: count, card: card))
        default:
            break
        }
    }
}

/// Serves `tracker://`, so the page needs no access to files.
@MainActor
private final class PageFiles: NSObject, WKURLSchemeHandler {
    private var reading: [ObjectIdentifier: Task<Void, Never>] = [:]
    private let web: URL
    private let pictures: URL
    private static let types = ["html": "text/html", "css": "text/css", "js": "text/javascript", "jpg": "image/jpeg",
                                "svg": "image/svg+xml", "png": "image/png", "ico": "image/x-icon"]

    init(web: URL, pictures: URL) {
        self.web = web
        self.pictures = pictures
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, let file = servedFile(for: url, web: web, pictures: pictures), let type = Self.types[file.pathExtension]
        else { return task.didFailWithError(URLError(.fileDoesNotExist)) }
        let key = ObjectIdentifier(task)
        reading[key] = Task {
            let data = await Task.detached { try? Data(contentsOf: file) }.value
            guard !Task.isCancelled else { return }
            reading[key] = nil
            guard let data else { return task.didFailWithError(URLError(.fileDoesNotExist)) }
            task.didReceive(URLResponse(url: url, mimeType: type, expectedContentLength: data.count, textEncodingName: "utf-8"))
            task.didReceive(data)
            task.didFinish()
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {
        reading.removeValue(forKey: ObjectIdentifier(task))?.cancel()
    }
}

/// The panel is almost never the key window, and WebKit would swallow the first click in one that isn't.
private final class FirstClickWebView: WKWebView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private extension CGRect {
    init?(_ rect: [String: Double]) {
        guard let x = rect["x"], let y = rect["y"], let width = rect["width"], let height = rect["height"] else { return nil }
        self.init(x: x, y: y, width: width, height: height)
    }
}
