import UIKit
import WebKit

/// Affiche l'appli Clic&Clap (la même que sur le web) et lui donne accès, via « natif », à la photothèque de l'iPhone.
final class WebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate,
                               WKScriptMessageHandlerWithReply, WKDownloadDelegate {

    static let site = URL(string: "https://triphotos.calendrier-12f4ca39.workers.dev/")!
    private var web: WKWebView!
    private let photos = PontPhotos()
    private var secoursCharge = false
    private var telechargements: [WKDownload: URL] = [:]

    override func loadView() {
        let conf = WKWebViewConfiguration()
        conf.websiteDataStore = .default()
        conf.allowsInlineMediaPlayback = true
        conf.mediaTypesRequiringUserActionForPlayback = []
        let ucc = WKUserContentController()
        ucc.addScriptMessageHandler(self, contentWorld: .page, name: "natif")
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        let js = "window.CLICCLAP_NATIF = {version: '\(version)', build: '\(build)'}; document.documentElement.classList.add('natif');"
        ucc.addUserScript(WKUserScript(source: js, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        conf.userContentController = ucc
        web = WKWebView(frame: .zero, configuration: conf)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = false
        web.backgroundColor = .systemBackground
        web.isOpaque = false
        if #available(iOS 16.4, *) { web.isInspectable = true }
        photos.presentateur = self
        view = web
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        web.load(URLRequest(url: Self.site, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 20))
    }

    func retourAuPremierPlan() {
        web.evaluateJavaScript("window.natifPremierPlan && window.natifPremierPlan()", completionHandler: nil)
    }

    // Hors connexion : on affiche la copie de l'appli rangée dans l'app (mêmes données, même adresse)
    private func chargerSecours() {
        guard !secoursCharge, let u = Bundle.main.url(forResource: "index", withExtension: "html"),
              let html = try? String(contentsOf: u, encoding: .utf8) else { return }
        secoursCharge = true
        web.loadHTMLString(html, baseURL: Self.site)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let e = error as NSError
        if e.domain == NSURLErrorDomain && e.code != NSURLErrorCancelled { chargerSecours() }
    }

    // Mémoire pleine pendant un gros rangement : l'iPhone ferme la page ; on la rouvre (ce qui est rangé est gardé)
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        UIApplication.shared.isIdleTimerDisabled = false
        if secoursCharge { secoursCharge = false; chargerSecours() } else { webView.load(URLRequest(url: Self.site)) }
    }

    // ----------------------------------------------------------------- pont JavaScript → iPhone
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let corps = message.body as? [String: Any], let cmd = corps["cmd"] as? String else {
            replyHandler(nil, "commande invalide"); return
        }
        Task { @MainActor in
            do {
                let r = try await self.photos.executer(cmd, corps)
                replyHandler(r, nil)
            } catch {
                replyHandler(nil, error.localizedDescription)
            }
        }
    }

    // ----------------------------------------------------------------- liens, fenêtres, téléchargements
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.shouldPerformDownload { decisionHandler(.download); return }
        if let u = navigationAction.request.url, let s = u.scheme?.lowercased() {
            let interne = (u.host == Self.site.host) || ["about", "blob", "data"].contains(s)
            if !interne && navigationAction.targetFrame?.isMainFrame != false && (s == "http" || s == "https" || s == "mailto" || s == "tel" || s == "sms" || s == "shortcuts") {
                UIApplication.shared.open(u); decisionHandler(.cancel); return
            }
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if navigationResponse.canShowMIMEType { decisionHandler(.allow) } else { decisionHandler(.download) }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let dossier = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: dossier, withIntermediateDirectories: true)
        let nom = suggestedFilename.isEmpty ? "Clic&Clap" : suggestedFilename
        let u = dossier.appendingPathComponent(nom)
        telechargements[download] = u
        completionHandler(u)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let u = telechargements.removeValue(forKey: download) else { return }
        let a = UIActivityViewController(activityItems: [u], applicationActivities: nil)
        a.popoverPresentationController?.sourceView = view
        a.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(a, animated: true)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        telechargements.removeValue(forKey: download)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = navigationAction.request.url {
            if u.host == Self.site.host { webView.load(navigationAction.request) } else { UIApplication.shared.open(u) }
        }
        return nil
    }

    // ----------------------------------------------------------------- alert / confirm / prompt
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        presenterOuAbandon(a) { completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Annuler", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        presenterOuAbandon(a) { completionHandler(false) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let a = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        a.addTextField { $0.text = defaultText }
        a.addAction(UIAlertAction(title: "Annuler", style: .cancel) { _ in completionHandler(nil) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(a.textFields?.first?.text) })
        presenterOuAbandon(a) { completionHandler(nil) }
    }

    private func presenterOuAbandon(_ a: UIViewController, sinon: () -> Void) {
        if presentedViewController == nil && view.window != nil { present(a, animated: true) } else { sinon() }
    }
}
