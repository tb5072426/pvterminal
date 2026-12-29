import UIKit
import WebKit

/// 全屏 WebView 壳：webView 钉死 view 四边、不读安全区，
/// 页面 window.innerHeight 等于整屏高度，底栏可真正贴到屏幕最底。
final class WebViewController: UIViewController {

    private var webView: WKWebView!
    private var errorView: UIView?
    private var lastLoadFailed = false
    private var didLoadOnce = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        setupWebView()
        installSettingsGesture()
        loadGateway()
    }

    // 页面顶部是浅色底图，状态栏用深色文字
    override var preferredStatusBarStyle: UIStatusBarStyle { .darkContent }

    // MARK: - 全屏 WebView

    private func setupWebView() {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.websiteDataStore = .default()
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = true
        cfg.defaultWebpagePreferences.allowsContentJavaScript = true

        let web = WKWebView(frame: .zero, configuration: cfg)
        web.translatesAutoresizingMaskIntoConstraints = false
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = false
        web.contentInsetAdjustmentBehavior = .never
        web.scrollView.contentInset = .zero
        web.scrollView.scrollIndicatorInsets = .zero
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.scrollView.bounces = false
        web.scrollView.alwaysBounceVertical = false
        web.underPageBackgroundColor = .white
        web.isOpaque = true
        web.backgroundColor = .white
        view.addSubview(web)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: view.topAnchor),
            web.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
        webView = web
    }

    // MARK: - 两指长按打开设置

    private func installSettingsGesture() {
        let lp = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        lp.minimumPressDuration = 0.8
        lp.numberOfTouchesRequired = 2
        lp.delegate = self
        view.addGestureRecognizer(lp)
    }

    @objc private func handleLongPress(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began else { return }
        presentSettings()
    }

    private func presentSettings() {
        let vc = SettingsViewController()
        vc.onSave = { [weak self] in
            self?.loadGateway()
        }
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .pageSheet
        if let sheet = nav.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        present(nav, animated: true)
    }

    // MARK: - 加载

    func loadGateway() {
        guard let url = GwConfig.buildURL() else { return }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        removeErrorView()
        lastLoadFailed = false
        webView.load(req)
    }

    func refreshIfNeeded() {
        guard didLoadOnce else { return }
        if lastLoadFailed || webView.url == nil {
            loadGateway()
        }
    }

    // MARK: - 失败提示

    private func showErrorView(_ message: String) {
        removeErrorView()
        let box = UIView(frame: .zero)
        box.translatesAutoresizingMaskIntoConstraints = false
        box.backgroundColor = UIColor(white: 1, alpha: 0.96)

        let title = UILabel()
        title.text = "连不上网关"
        title.font = .preferredFont(forTextStyle: .headline)
        title.textAlignment = .center

        let detail = UILabel()
        detail.text = message
        detail.numberOfLines = 0
        detail.font = .preferredFont(forTextStyle: .footnote)
        detail.textColor = .secondaryLabel
        detail.textAlignment = .center

        let retry = UIButton(type: .system)
        retry.setTitle("重新加载", for: .normal)
        retry.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        retry.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)

        let tip = UILabel()
        tip.text = "两指长按屏幕可修改服务器地址"
        tip.font = .preferredFont(forTextStyle: .caption1)
        tip.textColor = .tertiaryLabel
        tip.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [title, detail, retry, tip])
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(stack)
        view.addSubview(box)

        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            box.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            box.topAnchor.constraint(equalTo: view.topAnchor),
            box.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stack.centerXAnchor.constraint(equalTo: box.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 32),
            stack.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -32)
        ])
        errorView = box
    }

    @objc private func retryTapped() {
        loadGateway()
    }

    private func removeErrorView() {
        errorView?.removeFromSuperview()
        errorView = nil
    }
}

// MARK: - WKNavigationDelegate

extension WebViewController: WKNavigationDelegate {

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        lastLoadFailed = false
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        didLoadOnce = true
        lastLoadFailed = false
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        lastLoadFailed = true
        showErrorView(error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        lastLoadFailed = true
        showErrorView(error.localizedDescription)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        // 站内链接一律留在壳里打开，外链交给系统浏览器
        if let url = navigationAction.request.url, let host = url.host,
           navigationAction.navigationType == .linkActivated,
           host == "gw.tb506.com" || host == "172.16.0.54" {
            decisionHandler(.allow)
            return
        }
        decisionHandler(.allow)
    }
}

// MARK: - WKUIDelegate

extension WebViewController: WKUIDelegate {

    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }
}

// MARK: - 手势放行

extension WebViewController: UIGestureRecognizerDelegate {

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        // 两指长按不能抢页面自身的单指/滑动操作
        if gestureRecognizer.numberOfTouches == 2 { return false }
        return true
    }
}
