import Foundation
import WebKit
import ToolboxCore

/// Only this session's indexed static resources have a URL. No file: access grant
/// is passed to WebKit for a third-party page.
final class LocalWebResources: NSObject, WKURLSchemeHandler {
    static let scheme = "zbox-local"
    static let origin = "zbox-local://app/"
    static let gestures = WKContentWorld.world(name: "zbox.local.gestures")
    private let session: LocalWebSession
    let entry: URL

    init(session: LocalWebSession) throws {
        self.session = session
        guard let origin = URL(string: Self.origin) else { throw WireError.invalid }
        entry = origin.appendingPathComponent(session.manifest.entry)
        super.init()
    }

    static func resourcePath(_ url: URL) -> String? {
        guard url.absoluteString.hasPrefix(origin), url.user == nil, url.password == nil, url.port == nil,
              let pieces = URLComponents(url: url, resolvingAgainstBaseURL: false),
              pieces.percentEncodedPath.hasPrefix("/"), let path = String(pieces.percentEncodedPath.dropFirst()).removingPercentEncoding,
              WebConfiguration.safeKey(path), WebResource.mimeType(for: path) != nil else { return nil }
        return path
    }

    func isEntry(_ url: URL) -> Bool {
        Self.resourcePath(url) == session.manifest.entry
    }

    func response(for request: URLRequest) throws -> (URLResponse, Data) {
        guard session.active, request.httpMethod == "GET", let url = request.url,
              let path = Self.resourcePath(url), let type = WebResource.mimeType(for: path),
              type != "text/html" || isEntry(url) else { throw WireError.invalid }
        let data = try session.index.read(path, in: session.policy.root)
        if session.manifest.schemaVersion == 3 { try WebResource.validate(path: path, data: data) }
        // Third-party v1/v2 pages may have inline scripts. Neither policy permits
        // worker contexts, remote dependencies, dynamic eval or outbound requests.
        let script = session.manifest.schemaVersion == 3 ? "" : " 'unsafe-inline'"
        let headers = [
            "Content-Type": type + (type == "text/html" ? "; charset=utf-8" : ""),
            "Content-Length": String(data.count),
            "Cache-Control": "no-store",
            "X-Content-Type-Options": "nosniff",
            "Referrer-Policy": "no-referrer",
            "X-DNS-Prefetch-Control": "off",
            "Permissions-Policy": "camera=(), microphone=(), geolocation=(), display-capture=(), clipboard-read=(), clipboard-write=(), payment=(), usb=()",
            "Content-Security-Policy": [
                "default-src 'none'", "script-src 'self' zbox-local:\(script)",
                "style-src 'self' zbox-local: 'unsafe-inline'", "img-src 'self' zbox-local: data:",
                "font-src 'self' zbox-local: data:", "connect-src 'none'", "worker-src 'none'",
                "frame-src 'none'", "frame-ancestors 'none'", "object-src 'none'",
                "base-uri 'none'", "form-action 'none'", "manifest-src 'none'"
            ].joined(separator: "; "),
            // ES module loads can be CORS requests from an opaque custom origin.
            // The private handler is exclusive to this one WKWebView.
            "Access-Control-Allow-Origin": "*"
        ]
        guard let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) else {
            throw WireError.invalid
        }
        return (response, data)
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        // Synchronous delivery on WebKit's delegate queue leaves no completion
        // outstanding after stopURLSchemeTask or a session change.
        do {
            let (response, data) = try response(for: urlSchemeTask.request)
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(data)
            urlSchemeTask.didFinish()
        } catch {
            urlSchemeTask.didFailWithError(URLError(.cannotLoadFromNetwork))
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {}

    /// Compile and install before *any* navigation. Failure must never fall back to
    /// loadFileURL or a view with missing rules.
    static let rules = """
    [
        {"trigger":{"url-filter":".*"},"action":{"type":"block"}},
        {"trigger":{"url-filter":"^zbox-local://app/"},"action":{"type":"ignore-previous-rules"}},
        {"trigger":{"url-filter":"^data:","resource-type":["image","font"]},"action":{"type":"ignore-previous-rules"}}
    ]
    """

    func configure(_ configuration: WKWebViewConfiguration, gestures handler: WKScriptMessageHandler) {
        configuration.setURLSchemeHandler(self, forURLScheme: Self.scheme)
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.isElementFullscreenEnabled = false
        configuration.allowsAirPlayForMediaPlayback = false
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        let controller = configuration.userContentController
        controller.add(handler, contentWorld: Self.gestures, name: "activation")
        controller.addUserScript(WKUserScript(source: Self.gestureCapture, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: true, in: Self.gestures))
        controller.addUserScript(WKUserScript(source: Self.offlineEnvironment, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false))
    }

    // This isolated world has no page-defined event handlers or prototypes, and
    // its message channel is invisible to page scripts. Native code separately
    // checks the owning foreground window, expiry and single consumption.
    private static let gestureCapture = """
    (() => {
      let keyboard = false;
      const active = e => {
        if (!e.isTrusted || e.repeat) return;
        if (e.type === 'click' && e.button !== 0) return;
        if (e.type === 'keydown' && !['Enter', ' '].includes(e.key) &&
            !((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === 'c')) return;
        // A button activated by Return or Space receives a synthetic trusted
        // click after keydown. It must not replenish an already-used grant.
        if (e.type === 'click' && keyboard && e.detail === 0) { keyboard = false; return; }
        keyboard = e.type === 'keydown';
        window.webkit.messageHandlers.activation.postMessage('user');
      };
      window.addEventListener('click', active, true);
      window.addEventListener('keydown', active, true);
      for (const event of ['drop', 'dragover', 'dragenter']) {
        window.addEventListener(event, e => { e.preventDefault(); e.stopImmediatePropagation(); }, true);
      }
    })();
    """

    // Defense in depth for browser features beyond connect-src. Disable these
    // in every frame before author scripts run. An unsupported WebKit setup
    // must fail the bootstrap check rather than opening in a weaker mode.
    private static let offlineEnvironment = """
    (() => {
      let startupFailed = false;
      window.addEventListener('error', event => {
        if (!event.isTrusted) return;
        const source = event.target;
        if ((source.tagName === 'SCRIPT' && source.src.startsWith('zbox-local:')) ||
            (source.tagName === 'LINK' && source.rel === 'stylesheet' && source.href.startsWith('zbox-local:')) ||
            (event instanceof ErrorEvent && event.filename.startsWith('zbox-local:'))) startupFailed = true;
      }, true);
      Object.defineProperty(window, '__zboxStartupFailed', {get: () => startupFailed});
      const disable = (target, names) => {
        for (const name of names) {
          if (!(name in target)) continue;
          Object.defineProperty(target, name, {value: undefined, writable: false, configurable: false});
        }
      };
      disable(window, ['RTCPeerConnection', 'webkitRTCPeerConnection', 'WebTransport',
        'WebSocket', 'EventSource', 'Worker', 'SharedWorker', 'Notification', 'PaymentRequest',
        'webkitRequestFileSystem', 'showOpenFilePicker', 'showSaveFilePicker', 'showDirectoryPicker']);
      disable(Navigator.prototype, ['geolocation', 'clipboard', 'mediaDevices', 'getUserMedia',
        'webkitGetUserMedia', 'serviceWorker', 'sendBeacon', 'share', 'bluetooth', 'usb', 'serial']);
      Object.defineProperty(window, '__zboxOffline', {value: true});
    })();
    """
}

/// Install this delegate exclusively on local views. Official apps keep their
/// existing file-picker behavior and default WebKit permission decisions.
extension LocalWebResources: WKUIDelegate {
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        completionHandler(nil)
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }

    @available(macOS 27, *)
    func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }
}
