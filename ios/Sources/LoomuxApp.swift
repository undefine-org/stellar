import SwiftUI
import WebKit
import UIKit

private let kServerUrlKey = "loomux_server_url"

@main
struct LoomuxApp: App {
    @State private var serverUrl: String = UserDefaults.standard.string(forKey: kServerUrlKey) ?? ""
    @State private var showSetup: Bool = (UserDefaults.standard.string(forKey: kServerUrlKey) ?? "").isEmpty
    @State private var proposed = ""
    @State private var isOffline: Bool = false
    @State private var reloadToken: Int = 0

    init() {
        EnchantHost.shared.bootIfNeeded()
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                Color(red: 0.063, green: 0.063, blue: 0.055).ignoresSafeArea()
                if showSetup || serverUrl.isEmpty {
                    SetupView(serverUrl: $serverUrl, showSetup: $showSetup, proposed: $proposed)
                } else {
                    LoomuxWebView(
                        serverUrl: serverUrl,
                        reloadToken: reloadToken,
                        onOfflineChanged: { offline in
                            isOffline = offline
                        },
                        onChangeServer: {
                            isOffline = false
                            showSetup = true
                        }
                    )
                    .ignoresSafeArea(.container, edges: .bottom)

                    if isOffline {
                        OfflineOverlayView(
                            serverUrl: serverUrl,
                            onRetry: {
                                isOffline = false
                                reloadToken += 1
                            },
                            onChangeServer: {
                                isOffline = false
                                showSetup = true
                            }
                        )
                    }
                }
            }
            .preferredColorScheme(.dark)
            .onOpenURL { url in
                guard url.scheme == "loomux", url.host == "pair",
                      let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
                      let raw = comps.queryItems?.first(where: { $0.name == "url" })?.value,
                      !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    return
                }
                proposed = normalizeUrl(raw)
                isOffline = false
                showSetup = true
            }
        }
    }
}

private func normalizeUrl(_ raw: String) -> String {
    var u = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    if !u.hasPrefix("http://") && !u.hasPrefix("https://") {
        u = "http://" + u
    }
    while u.hasSuffix("/") { u.removeLast() }
    return u
}

struct OfflineOverlayView: View {
    let serverUrl: String
    let onRetry: () -> Void
    let onChangeServer: () -> Void

    var body: some View {
        ZStack {
            Color(red: 0.078, green: 0.078, blue: 0.075).opacity(0.94).ignoresSafeArea()
            VStack(spacing: 14) {
                Text("Connection interrupted")
                    .font(.system(.title3, design: .monospaced).bold())
                    .foregroundColor(.white)
                Text("Make sure Tailscale is enabled and Stellar is running at \(serverUrl).")
                    .font(.subheadline)
                    .foregroundColor(.gray)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                Button(action: onRetry) {
                    Text("Retry Connection")
                        .font(.headline)
                        .frame(maxWidth: 240)
                        .padding(13)
                        .background(Color(red: 0.92, green: 0.37, blue: 0.16))
                        .foregroundColor(.white)
                        .cornerRadius(10)
                }
                Button(action: onChangeServer) {
                    Text("Change Server")
                        .font(.subheadline.bold())
                        .frame(maxWidth: 240)
                        .padding(12)
                        .background(Color(white: 0.16))
                        .foregroundColor(.white)
                        .cornerRadius(10)
                }
            }
            .padding(24)
        }
    }
}

struct SetupView: View {
    @Binding var serverUrl: String
    @Binding var showSetup: Bool
    @Binding var proposed: String
    @State private var input = ""
    private var endpoint: String? {
        let value = normalizeUrl(input)
        guard let url = URLComponents(string: value),
              let host = url.host, !host.isEmpty, url.path.isEmpty,
              url.user == nil, url.password == nil, url.fragment == nil,
              url.query == nil, (1...65535).contains(url.port ?? 80)
              else { return nil }
        return value
    }

    private func connect() {
        guard let url = endpoint else { return }
        UserDefaults.standard.set(url, forKey: kServerUrlKey)
        serverUrl = url
        proposed = ""
        showSetup = false
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Label("STELLAR", systemImage: "sparkles")
                    .font(.headline.monospaced()).foregroundColor(.orange)
                Text("Bring your work with you").font(.largeTitle.bold())
                Text("Open Today for decisions and checks. Jump back into a live session from your phone.")
                    .foregroundColor(.secondary)
                Label("Press Alt+m on your workstation and scan the QR code, or enter its private address.", systemImage: "qrcode")
                    .font(.callout)
                TextField("http://work:7744", text: $input)
                    .accessibilityLabel("Workstation address")
                    .textInputAutocapitalization(.never).autocorrectionDisabled(true)
                    .keyboardType(.URL).submitLabel(.go).onSubmit(connect)
                    .padding().background(Color(white: 0.14)).cornerRadius(14)
                if endpoint == nil && !input.isEmpty {
                    Text("Use a host and optional port.").font(.caption).foregroundColor(.orange)
                }
                Button(action: connect) {
                    Text("Connect to workstation").frame(maxWidth: .infinity).padding(8)
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .tint(.orange).foregroundColor(.black).disabled(endpoint == nil)
                if !serverUrl.isEmpty {
                    Button("Keep current workstation") { proposed = ""; showSetup = false }
                }
            }.padding(24)
        }
        .onAppear { input = proposed.isEmpty ? serverUrl : proposed }
        .onChange(of: proposed) { value in input = value }
    }
}

struct LoomuxWebView: UIViewRepresentable {
    let serverUrl: String
    let reloadToken: Int
    let onOfflineChanged: (Bool) -> Void
    let onChangeServer: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(serverUrl: serverUrl, onOfflineChanged: onOfflineChanged, onChangeServer: onChangeServer)
    }

    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        let ucc = WKUserContentController()
        ucc.add(context.coordinator, name: "loomux")

        let ready = EnchantHost.shared.isReady
        let readyStr = ready ? "true" : "false"
        let evalProp = ready
            ? ", evalLocal: (code) => { try { return prompt('__loomux_eval__:' + String(code||'')); } catch(e) { return 'error: ' + e; } }"
            : ""
        let escapedUrl = serverUrl.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
        let bridgeJs = """
        window.LoomuxNative = {
          isNative: () => true,
          hasEnchantRuntime: () => \(readyStr),
          getServerUrl: () => '\(escapedUrl)',
          vibrate: (ms) => { window.webkit.messageHandlers.loomux.postMessage({op:'vibrate', ms: ms||12}); },
          haptic: (kind) => { window.webkit.messageHandlers.loomux.postMessage({op:'haptic', kind: String(kind||'light')}); },
          changeServer: () => { window.webkit.messageHandlers.loomux.postMessage({op:'changeServer'}); },
          testNotification: () => { window.webkit.messageHandlers.loomux.postMessage({op:'testNotification'}); }\(evalProp)
        };
        """
        ucc.addUserScript(WKUserScript(source: bridgeJs, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        cfg.userContentController = ucc

        let webView = WKWebView(frame: .zero, configuration: cfg)
        webView.uiDelegate = context.coordinator
        webView.navigationDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 0.063, green: 0.063, blue: 0.055, alpha: 1.0)
        webView.scrollView.backgroundColor = webView.backgroundColor
        webView.scrollView.keyboardDismissMode = .interactive

        context.coordinator.lastReloadToken = reloadToken
        if let url = URL(string: serverUrl) {
            webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10))
        }
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        if context.coordinator.lastReloadToken != reloadToken {
            context.coordinator.lastReloadToken = reloadToken
            if let url = URL(string: serverUrl) {
                uiView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10))
            }
        }
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKUIDelegate, WKNavigationDelegate {
        let serverUrl: String
        let onOfflineChanged: (Bool) -> Void
        let onChangeServer: () -> Void
        var lastReloadToken: Int = 0

        init(serverUrl: String, onOfflineChanged: @escaping (Bool) -> Void, onChangeServer: @escaping () -> Void) {
            self.serverUrl = serverUrl
            self.onOfflineChanged = onOfflineChanged
            self.onChangeServer = onChangeServer
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async { self.onOfflineChanged(false) }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async { self.onOfflineChanged(true) }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async { self.onOfflineChanged(true) }
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let op = body["op"] as? String else { return }
            switch op {
            case "vibrate":
                let ms = (body["ms"] as? Int) ?? 12
                let style: UIImpactFeedbackGenerator.FeedbackStyle = ms >= 24 ? .heavy : (ms >= 16 ? .medium : .light)
                let gen = UIImpactFeedbackGenerator(style: style)
                gen.impactOccurred()
            case "haptic":
                let kind = (body["kind"] as? String) ?? "light"
                if kind == "approve" || kind == "done" {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                } else if kind == "blocked" || kind == "urgent" {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                } else {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                }
            case "changeServer":
                DispatchQueue.main.async { self.onChangeServer() }
            default:
                break
            }
        }

        func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
            let prefix = "__loomux_eval__:"
            if prompt.hasPrefix(prefix) {
                let code = String(prompt.dropFirst(prefix.count))
                completionHandler(EnchantHost.shared.evalLocal(code))
            } else {
                completionHandler(defaultText)
            }
        }
    }
}
