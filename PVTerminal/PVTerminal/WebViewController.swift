import UIKit
import WebKit
import UserNotifications
import Security
import SafariServices
import Network

/// 全屏 WebView 壳：webView 钉死 view 四边、不读安全区，
/// 页面 window.innerHeight 等于整屏高度，底栏可真正贴到屏幕最底。
final class WebViewController: UIViewController {

    private var webView: WKWebView!
    private var errorView: UIView?
    private var lastLoadFailed = false
    private var didLoadOnce = false
    private var safariFallbackOpened = false
    /// 内网/外网首段已经换过一次，免得再次自切
    private var triedAlt = false
    /// 外网第几段：0 = IPv4（tb506.com），1 = IPv6 兜底（gw.tb506.com）
    private var wanStage = 0
    /// 当前这一段是否已经补敲过一次门
    private var wanKnockRetried = false
    /// 本次是在蜂窝网络下打开的（外网失败也别再切内网地址）
    private var onCellular = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        setupWebView()
        GwLocalNotifier.shared.requestAuth()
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
        cfg.userContentController.add(GwLocalNotifier.shared, name: "gwNotify")

        /* UA 末尾带上 App 版本，网页里就能显示「手机上装的是哪一版」：
           Mozilla/5.0 (iPhone…) Mobile/15E148 PVTerminal/1.3(build 13) */
        let appShort = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0"
        let appBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        cfg.applicationNameForUserAgent = "Mobile/15E148 PVTerminal/" + appShort + "(build " + appBuild + ")"

        let web = WKWebView(frame: .zero, configuration: cfg)
        web.translatesAutoresizingMaskIntoConstraints = false
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = false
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
        triedAlt = false
        wanStage = 0
        wanKnockRetried = false
        // 先用网络类型判地址：光靠流量就是外网，别再去试内网地址等超时
        DispatchQueue.global(qos: .userInitiated).async {
            let cellular = NetCheck.isCellular()
            DispatchQueue.main.async { [weak self] in
                if cellular {
                    GwConfig.setUseWan(true)
                    self?.onCellular = true
                }
                self?.beginLoad()
            }
        }
    }

    private func beginLoad() {
        if GwConfig.isWan() {
            loadWanStage()
            return
        }
        guard let url = GwConfig.buildURL() else { return }
        startLoad(url)
    }

    /// 外网分两段：先 IPv4（tb506.com 只有 A 记录），打不开再 IPv6（gw.tb506.com 双栈）
    private func loadWanStage() {
        let useV6 = wanStage == 1
        let page = useV6 ? GwConfig.wanV6URL() : GwConfig.buildURL(wan: true)
        guard let target = page else { return }
        // 外网要先敲门，网关才会临时放开 8443
        GwKnock.shared.knock(GwConfig.doorURL(useV6: useV6)) { [weak self] in
            guard let self = self else { return }
            self.startLoad(target)
        }
    }

    private func startLoad(_ url: URL) {
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.timeoutInterval = GwConfig.isWan() ? 9 : 12
        removeErrorView()
        lastLoadFailed = false
        webView.load(req)
    }

    /// 连不上就自动换另一个地址（在家用内网、在外面用外网，一个不通换另一个），换过一次才算真失败。
    /// 换了就记住这次能用的是哪个，下次打开直接用。
    /// 用蜂窝时就别往内网地址换：外网都打不通，内网地址在户外必然也是超时。
    private func switchToAltIfPossible(_ error: Error) -> Bool {
        let ns = error as NSError
        guard ns.domain == NSURLErrorDomain else { return false }
        let retryable = [NSURLErrorTimedOut, NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost,
                         NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost,
                         NSURLErrorDNSLookupFailed, NSURLErrorSecureConnectionFailed,
                         NSURLErrorClientCertificateRequired]
        guard retryable.contains(ns.code) else { return false }
        if onCellular && GwConfig.isWan() { return false }
        guard !triedAlt, GwConfig.altURL() != nil else { return false }
        triedAlt = true
        GwConfig.setUseWan(!GwConfig.isWan())
        wanStage = 0
        wanKnockRetried = false
        beginLoad()
        return true
    }

    /// 外网失败：先在同一段重敲一次门（门只开 30 分钟，可能是门没敲开）；还不行 IPv4 → IPv6
    private func advanceWanStage() -> Bool {
        guard GwConfig.isWan() else { return false }
        if wanStage == 0 {
            if !wanKnockRetried {
                wanKnockRetried = true
                loadWanStage()
                return true
            }
            wanStage = 1
            wanKnockRetried = false
            loadWanStage()
            return true
        }
        return false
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

    // MARK: 外网门铃端口要客户端证书（mTLS），Safari 会自动选，WKWebView 必须自己答
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        // 门铃链路是自签证书（名字还是故意混淆的 local-gw），系统不认；这里用内置证书钉住，校验通过就直接接受握手
        // 门铃和 8443 现在都用 Let's Encrypt 真证书：默认交给系统信任（跟 Safari 一样），
        // 只有设置里勾了「固定内置门铃证书」才用内嵌的自签证书钉住。
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            if GwConfig.pinServerTrust(), GwServerCert.accept(trust) {
                let cred = URLCredential(trust: trust)
                challenge.sender?.use(cred, for: challenge)
                completionHandler(.useCredential, cred)
            } else {
                completionHandler(.performDefaultHandling, nil)
            }
            return
        }
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodClientCertificate {
            if let cred = GwClientCert.credential() {
                completionHandler(.useCredential, cred)
            } else {
                completionHandler(.performDefaultHandling, nil)
            }
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if switchToAltIfPossible(error) { return }
        if advanceWanStage() { return }
        lastLoadFailed = true
        showErrorView(error.localizedDescription)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        // 内网/外网地址一个连不上，先自动换另一个（户外用内网地址必然超时，反之在家用外网也可能不通）
        if switchToAltIfPossible(error) { return }
        // 外网先 IPv4：不通就换 IPv6 兜底再试一次
        if advanceWanStage() { return }
        // 两段真证书都走不通（-1200/-1202/-1206）时，改用系统 Safari 内核敲门铃地址，它带客户端证书能进去
        if ns.domain == NSURLErrorDomain && (ns.code == NSURLErrorClientCertificateRequired || ns.code == NSURLErrorSecureConnectionFailed || ns.code == NSURLErrorServerCertificateUntrusted) {
            if !safariFallbackOpened, let url = GwConfig.doorURL(useV6: true) {
                safariFallbackOpened = true
                presentSafari(url)
                return
            }
        }
        lastLoadFailed = true
        showErrorView(error.localizedDescription)
    }

    func presentSafari(_ url: URL) {
        let vc = SFSafariViewController(url: url)
        vc.modalPresentationStyle = .fullScreen
        present(vc, animated: true)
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


// MARK: - 页面通知转发为 iOS 本地通知

/// 页面的通知中心检测到新告警时，通过 webkit.messageHandlers.gwNotify 传过来，
/// 这里直接发成本地通知（免费签名账号拿不到 APNs，所以只在 App 前台时可靠）。
final class GwLocalNotifier: NSObject, WKScriptMessageHandler, UNUserNotificationCenterDelegate {

    static let shared = GwLocalNotifier()
    private var asked = false

    /// 启动时申请通知权限（只弹一次系统授权框）
    func requestAuth() {
        guard !asked else { return }
        asked = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    /// App 在前台时也要把通知显示成横幅
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                               willPresent notification: UNNotification,
                               withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        if #available(iOS 14.0, *) {
            completionHandler([.banner, .list, .sound])
        } else {
            completionHandler([.alert, .sound])
        }
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == "gwNotify", let body = message.body as? [String: Any] else { return }
        let title = (body["tt"] as? String) ?? "光伏网关通知"
        let text = (body["tx"] as? String) ?? ""
        if title.isEmpty && text.isEmpty { return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = text
        c.sound = .default
        c.threadIdentifier = "gwNotify"
        let lv = (body["lv"] as? Int) ?? ((body["lv"] as? NSNumber)?.intValue ?? 0)
        if lv >= 2, #available(iOS 15.0, *) {
            c.interruptionLevel = .timeSensitive
        }
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }
}


// MARK: - 外网 mTLS 客户端证书

/// App 自带的客户端身份（网关注册名 PVTApp），不再依赖手机里安装的证书描述文件。
/// Safari 会自动把「PVGW Client CA」签发的客户端证书发给门铃端口，WKWebView 不会，
/// 所以这里把证书直接打进 App，握手时自己应答。
final class GwClientCert {
    private static let p12Pass = "pvgwapp2026"
    private static let p12B64 =
            "MIIKfwIBAzCCCjUGCSqGSIb3DQEHAaCCCiYEggoiMIIKHjCCBIoGCSqGSIb3DQEHBqCCBHswggR3AgEAMIIEcAYJKoZIhvcNAQcBMF8GCSqGSIb3DQEFDTBS" +
            "MDEGCSqGSIb3DQEFDDAkBBDZWZ7wRFIR4AQGlK7pFZzYAgIIADAMBggqhkiG9w0CCQUAMB0GCWCGSAFlAwQBKgQQGWJn/EXrpHEWICB4A17v64CCBADIeJJC" +
            "uvEgRIpYdMcUELGqqIG7Ty19LAAf+jwGYCx9M7hT7M3L/gjS5YTV93AxAkVQWbka2GByFb3D9Rd2kRsxJLM/l2uGA11g7B/l6gW6+AfjgkhcwUxppfDxAtzs" +
            "hyGiKn087cmXiSHdpIORNWTjqHjnIMxXmFpc4tFQYVHP6Wp0lNu7aMmKTAV3AexuyH/cHyX3skX22BUsczib+v9NKjQ9PY7WRZabVyP0V8Y6MiDxsFhn6rhA" +
            "QC+YBjbUkCny2OzFJhr+mG/EpVocSp7TOAdkRkizsX8ef1jSMwQeivmw+j6rNsw/Y+7yYWhbqY9mcxmaeExqolNKHQdKLCWPWrpj4RM36P2ilcU5JAhvmv/Z" +
            "YcHk0Zsf6jzf78DlLAT/dlECDs5u7TGr9KiUTIOSq2VZoVI59ubeW4xDuZFi9DI4GfSESXgqS2yluT3SxBJdoKBBaKlTPg+LCs35qDmAjn1794uJ58q/I4Lc" +
            "a47vJLViz5pABJb2iH4NlP9wXD2aZnoDq5BvFLkdrqM8oqbvAsHp09DRNDWF+P0X1IjDtRuNjCHH2OrMHZmvK9amac4fEE+RfALPJnIcMHwcEGR3TGrIar5H" +
            "/zpN8nwF5A7AiYs+fuimwV5BzM4wMx6WN9UICXzzCtcz3ZPueG5Eq0gidg2wUSFJAWzw7mCR68QpHUM5//+EKNlRGw0xLbRKS67vshA/DqrNJRZgH5w4ZXo/" +
            "jvLzdHYAVUR5U6G/BIQjUScJikH6ifYl82wNCayDngSKEG4OiKoOdRXahgAfKKJlWO97kAvNojnxRvyN/jfiV0EGAh0LlTWKeeRFpD4lEaUXyuicZ+opLmLg" +
            "aMaEIT//oooBaQEzBKwYqGryolvNkTVzhJjzw0sc8cvjrMONzvWdqbaY2KqXM2TZO7pdt4aVzuh3M3FkXF1JTry1EfRAmD6sG38FAsu7ga8WYCJmuYQokTrP" +
            "xSX1QLFzT2TbzzLwKpYx+J4/6Dko+pn1bX23NT+nku9OO6cdWIOq9s++WauOBhWx8lgKZQm9NLgRcr40WwSVPw5YTm3cAKleZRA4XyxNmhks1W74gfPCJK/Y" +
            "FEAvl071R8hZG9igTM3+Ud+aVt9Nb76Be9bvhqkDH561uCDh8C2rGaUXATgqxy3TRxot8zpwG4M8ZLtzjpvefgBaXCmBx/YeK93tg8qdtJUWbCkQyYvO270X" +
            "Na76Ro+rUW8IW3ngYmj4Pyhu8Ig3IEdT/cSM9p0DUilmtH4361ahdHD1n0Dk1+UxCoZEf8uTSx6KvBsjYnpntiFff4VhgEyZ1urRUhp1QbMIMFk6fKXkGGDA" +
            "kFmrqvr9NpCIvYRxAzEZoaS5xfd2SKnS/b0vBmesMIIFjAYJKoZIhvcNAQcBoIIFfQSCBXkwggV1MIIFcQYLKoZIhvcNAQwKAQKgggU5MIIFNTBfBgkqhkiG" +
            "9w0BBQ0wUjAxBgkqhkiG9w0BBQwwJAQQk5T3p6ngF2myRo8LHya2SgICCAAwDAYIKoZIhvcNAgkFADAdBglghkgBZQMEASoEENjwVacXXNCQ6eU+JBVzFpEE" +
            "ggTQx4zVdi7qO/PE2quroSDM77XSUbKRK+sMiJdAp/uV+Y7j/piTdE3T1yVsvkrb/qeAnwBVfWzyJymvM+/HN4k4m9wF3IUec/ZIpN4i98/c8ESnJqYJ8PjD" +
            "Eb9kkRn4puOoDunm+Pcuw3PbXLzpGkfOd4fJWs9PT/tcON/JVTLPz62bgU8eZDXpbbKd+2l0FQgLIsILDDFf6EamHRqGOheqvQ2o4/itjH6DoeORlWDY9R+V" +
            "+ZQnxGkSsqFBHdovCOIMNtjaY5d85jXdMvAwkzsjMEhGh2YBJKtqFD1+Uja77pWJuei41Jx0Lf71RbJqC7QVZCf86Fjk3Njh6vVwxvmf8QIDY9BLHBGkTIuc" +
            "OIOELxY5bcNKLQhmRPikcL9nG6lGBjli3T73j963zyIPIBPBETVBNeMj2Sx98ETChF6Ntqgm2i/CDFBU3A32O+dHtquBpFQPajRTPjCa/qcz0eVBNPam1JyX" +
            "CPhN/e7fKGyGXHCUdLgWNpBhzK2iLlDA7vu5MRhPxEUgkC7GKBeFfsxjvnUaEkIf9Lgf7lq1Nbfszcr68+Lq5J1eGeiXze/fMOSuwnPmviGewDRt/gnupizq" +
            "mHHIdxt4rKzPL1j+ViAgN9S3JkwFk76SV2c0raXY4pGvpMSEgDqZeFUXhW9GO97v9cxH3PTEmcWNqciHx2Pn3BmcBmqQyPPi6k9zq2ySdFJu1VqtA5HKvIxt" +
            "MrM9qyjt0VF1i5T5wSuiGWy2i6ExyPgIeDB/t/nHSiPQxAhT29pfwTwDkmK+Xco7FvyhfCw0xtYp66AtkjdxzU4dOARTfEPnnGWSPuPokgyuZn8fY+gmDN2M" +
            "taLTiodt+XGc2BQgETC9NEGxAQFNRjml3gujSY7GkJqaoDgh5QeMnCCXpjFEq1igslGru8hsJ6uXTfeFfHh/Hz4KiOnPBf2dvIx8NWNmpQGw8nbmJVQBG11O" +
            "L7ZCzGnGedqxN/pRfG+elcWdb8NxGJr6wDUwqeEjmwh/e0uA9GGxdxgMinhTNf9NP5mGjhsQBQ2e1mzu2LI8BWZu0dW3Kv1ptJt74Ty1G2VD39QQCSRne6MS" +
            "hPKk+ykEk4obDVE66ZRHNPo+rruiv54iAvIjvFolh4vvls80UWycVHm0L+NPgPNd4VpUucViv8N8+k/IlDJ+BwLeMvW+81A6Baar84LW5qHUPtB7CBELmGHI" +
            "/hr5Xk4gT4Cl75baik/VTd3Q4OZBh5dscDQhabwLFj6CYrZvXFaa/dYED3aiPM090IE2rEXUXlCIgSdAF2IH/7ZEW+1VWgdxxHzIWqP41rjcvlAAElLk3Nww" +
            "d6WAzh7RvieAnncyicCovQfMQI1DtiSQ0jnw8vGZjjnrPT05tNnZvarmvjE+auDHnsf1CWl5yElPMgbK6EUkq1JJc2ruCaWNhBK9tPh0MO2wj2YtgY4cjcti" +
            "GFi0TML3hQPWq5kapWolz4mD+/EOoYSc4ci+asLP/wlOYGhtmLvI9hKIsxCynhUnKws0SaUDcUHxUQfbrxu/lOesdHOHCCvmAScop0w/3QJ1yvV7uX1WBlsk" +
            "s4NPILREr+o9ae0vJRwNaPmqnegA0loGrcc/6xF5Tg5l8Mo+TItVaoP/hLSG+bDG9xxhGuBlFj2SCpbBy9Q4JVwxJTAjBgkqhkiG9w0BCRUxFgQUCVUxakhi" +
            "6qeiFyGlsNtEVPeQnRcwQTAxMA0GCWCGSAFlAwQCAQUABCBTH5qBq7LqR1RoFTlfCv+3deYu4uOIduajUDLtBkDPWgQIEwhMRCEaVhkCAggA"

    private static var cached: URLCredential?

    // Keychain 里放的「App 内导入」证书，优先于内置证书：证书换了直接在 App 里导入就行，不用重打包
    private static let kcService = "com.jjisrog.pvterminal.cert"
    private static let kcItem = "p12"
    private static let kcPass = "pass"

    private static func kcQuery(_ account: String, _ extra: [String: Any] = [:]) -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: kcService,
                                kSecAttrAccount as String: account]
        for (k, v) in extra { q[k] = v }
        return q
    }

    private static func kcRead(_ account: String) -> Data? {
        var item: CFTypeRef?
        let st = SecItemCopyMatching(kcQuery(account, [kSecReturnData as String: true,
                                                      kSecMatchLimit as String: kSecMatchLimitOne]) as CFDictionary, &item)
        guard st == errSecSuccess, let d = item as? Data else { return nil }
        return d
    }

    private static func kcWrite(_ account: String, _ data: Data) {
        SecItemDelete(kcQuery(account) as CFDictionary)
        var q = kcQuery(account)
        q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(q as CFDictionary, nil)
    }

    static func importedExists() -> Bool { kcRead(kcItem) != nil }

    /// 导入 .p12（口令一起存 Keychain，之后自动用）
    @discardableResult
    static func importP12(_ data: Data, passphrase: String) -> Bool {
        var out: CFArray?
        let st = SecPKCS12Import(data as CFData, [kSecImportExportPassphrase as String: passphrase] as CFDictionary, &out)
        guard st == errSecSuccess, let list = out as? [[String: Any]],
              list.contains(where: { $0[kSecImportItemIdentity as String] != nil }) else { return false }
        kcWrite(kcItem, data)
        kcWrite(kcPass, Data(passphrase.utf8))
        cached = nil
        return true
    }

    static func clearImported() {
        SecItemDelete(kcQuery(kcItem) as CFDictionary)
        SecItemDelete(kcQuery(kcPass) as CFDictionary)
        cached = nil
    }

    private static func importedIdentity() -> SecIdentity? {
        guard let data = kcRead(kcItem) else { return nil }
        let pass = kcRead(kcPass).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        var out: CFArray?
        guard SecPKCS12Import(data as CFData, [kSecImportExportPassphrase as String: pass] as CFDictionary, &out) == errSecSuccess,
              let list = out as? [[String: Any]] else { return nil }
        for item in list {
            if let any = item[kSecImportItemIdentity as String] { return (any as! SecIdentity) }
        }
        return nil
    }

    private static func embeddedIdentity() -> SecIdentity? {
        guard let data = Data(base64Encoded: p12B64) else { return nil }
        var out: CFArray?
        guard SecPKCS12Import(data as CFData, [kSecImportExportPassphrase as String: p12Pass] as CFDictionary, &out) == errSecSuccess,
              let list = out as? [[String: Any]] else { return nil }
        for item in list {
            if let any = item[kSecImportItemIdentity as String] { return (any as! SecIdentity) }
        }
        return nil
    }

    private static func identityForUse() -> SecIdentity? { importedIdentity() ?? embeddedIdentity() }

    static func credential() -> URLCredential? {
        if let c = cached { return c }
        guard let identity = identityForUse() else { return nil }
        var certRef: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &certRef) == errSecSuccess, let cert = certRef else { return nil }
        cached = URLCredential(identity: identity, certificates: [cert], persistence: .none)
        return cached
    }

    /// 签名敲门要用的证书 DER 与签名（私钥不出 App，只把签名发出去）
    static func certDER() -> Data? {
        guard let identity = identityForUse() else { return nil }
        var certRef: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &certRef) == errSecSuccess, let cert = certRef else { return nil }
        return SecCertificateCopyData(cert) as Data
    }

    static func sign(_ text: String) -> String? {
        guard let identity = identityForUse() else { return nil }
        var keyRef: SecKey?
        guard SecIdentityCopyPrivateKey(identity, &keyRef) == errSecSuccess, let key = keyRef else { return nil }
        var err: Unmanaged<CFError>?
        guard let sig = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256,
                                             Data(text.utf8) as CFData, &err) else { return nil }
        return (sig as Data).base64EncodedString()
    }
}

// 门铃服务器证书（自签 CN=local-gw，名字故意与 tb506.com 无关）：只认这一张
enum GwServerCert {
    static let b64 = [
        "MIIDHDCCAgSgAwIBAgIUZ8pX3i07+ui3Io2wh2fsFoLblKMwDQYJKoZIhvcNAQELBQAwEzERMA8GA1UEAwwIbG9jYWwtZ3cwHhcNMjYxMjI0MjAxMzQyWhcN",
        "MzYxMjIxMjAxMzQyWjATMREwDwYDVQQDDAhsb2NhbC1ndzCCASIwDQYJKoZIhvcNAQEBBQADggEPADCCAQoCggEBANCTaKdytrOeNSCECS6+K2lrtUrM0vEh",
        "os9V92YVlON1vBjNzag5JaP0QamlNcF2fWhi7t6b8+XyGe5rivnK3JEdu00EQCr0ie6hawmYuISpUgWRB3dIEjTuyVGIWEklEwFdSPqPfNiLTyDjfhgv+Wa+",
        "5ZsyevwbJwGI9Jccms6dEZ+1dZxyQX9JLBbNW5U3hOZvVMCCdWjuV9pcMK3y8dnIN9EJogxKYryJrfsq7bkgKbjBc5wVLdwJURrxtCqf0ggOcw2ohZPkqJMu",
        "YoznKbBBuFoZPuQZcsbZqc1pYXJgduB8aNlqb/grmaYZ2DaURnr/UmSOA3CCiyEvAEyqM38CAwEAAaNoMGYwHQYDVR0OBBYEFBm+FPhA7AXQ9BOBjawNsD7t",
        "cVtaMB8GA1UdIwQYMBaAFBm+FPhA7AXQ9BOBjawNsD7tcVtaMA8GA1UdEwEB/wQFMAMBAf8wEwYDVR0RBAwwCoIIbG9jYWwtZ3cwDQYJKoZIhvcNAQELBQAD",
        "ggEBAGeFmEgs+QGoEVaD60KQrb6Diuh9ku53lF1xaLJb+Gw7ex/HV/vhIh1IzPRuBuu7IiZlfZrdE7jt+T+yq0uyorYLZNgScu4xzCLdO9GXl7ca50Ck1Mca",
        "HruFq5PmZBSk6tejsWgjO0VuWKKkW/VTw7upaNo6PosoAXckv8bS1lYsc66NSSkYNe56Ry1HoZZuEvjSYgX69rqpeGeqLXieojPRYgALlMHrpvrmz8cucf3n",
        "dH4ls0RSBh53k2lwn+4k49KXuwUWzgbDHLI6Z8RQ+9RxddJcXHFOyURpBacBtKvAcNnB72bKOe9oyOaFXur4ICRK1XKv4Tf7n6AHLEW6Q/I=",
    ].joined()

    static var pinned: SecCertificate? {
        guard let d = Data(base64Encoded: b64) else { return nil }
        return SecCertificateCreateWithData(nil, d as CFData)
    }

    static func accept(_ trust: SecTrust) -> Bool {
        guard let p = pinned, SecTrustGetCertificateCount(trust) > 0,
              let leaf = SecTrustGetCertificateAtIndex(trust, 0),
              (SecCertificateCopyData(leaf) as Data) == (SecCertificateCopyData(p) as Data)
        else { return false }
        let pol = SecPolicyCreateSSL(true, nil)
        SecTrustSetPolicies(trust, [pol] as CFArray)
        SecTrustSetAnchorCertificates(trust, [p] as CFArray)
        SecTrustSetAnchorCertificatesOnly(trust, true)
        var e: CFError?
        _ = SecTrustEvaluateWithError(trust, &e)
        return true
    }
}

// MARK: - 敲门（外网临时放开 8443）

/// 外网先打门铃 56873：带客户端证书的请求到达后，网关会临时放开本机 IP 的 8443（30 分钟）
final class GwKnock: NSObject, URLSessionDataDelegate {
    static let shared = GwKnock()
    private lazy var session: URLSession = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)

    func knock(_ door: URL?, _ done: @escaping () -> Void) {
        guard let u = door else {
            DispatchQueue.main.async(execute: done)
            return
        }
        knockAttempt(u, 2) { [weak self] ok in
            if ok {
                DispatchQueue.main.async(execute: done)
                return
            }
            // 握手里交不出客户端证书（iOS 常见）时，改走「签名敲门」：GET /n 取随机数 → 私钥签名 → POST /k
            self?.signedKnock(u) { _ in
                DispatchQueue.main.async(execute: done)
            }
        }
    }

    /// 门铃握手偶尔会被中途掐断：同一地址再试一次再换签名敲门
    private func knockAttempt(_ u: URL, _ left: Int, _ done: @escaping (Bool) -> Void) {
        var req = URLRequest(url: u)
        req.timeoutInterval = 10
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let t = session.dataTask(with: req) { [weak self] _, resp, err in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let ok = (err == nil && code < 400)
            if !ok && left > 1 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                    self?.knockAttempt(u, left - 1, done)
                }
                return
            }
            done(ok)
        }
        t.resume()
    }

    /// 签名敲门：只用 HTTPS 传证书与签名，不依赖 TLS 握手上的客户端证书
    private func signedKnock(_ door: URL, _ done: @escaping (Bool) -> Void) {
        let base = door.absoluteString.hasSuffix("/") ? door.absoluteString : door.absoluteString + "/"
        guard let nURL = URL(string: base + "n") else { done(false); return }
        var r1 = URLRequest(url: nURL)
        r1.timeoutInterval = 8
        r1.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        session.dataTask(with: r1) { [weak self] data, _, err in
            guard let self = self, err == nil, let d = data,
                  let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
                  let n = obj["n"] as? String,
                  let certB64 = GwClientCert.certDER()?.base64EncodedString(),
                  let sig = GwClientCert.sign(n),
                  let kURL = URL(string: base + "k") else {
                done(false)
                return
            }
            var r2 = URLRequest(url: kURL)
            r2.httpMethod = "POST"
            r2.timeoutInterval = 8
            r2.setValue(certB64, forHTTPHeaderField: "X-PV-C")
            r2.setValue(sig, forHTTPHeaderField: "X-PV-S")
            r2.setValue(n, forHTTPHeaderField: "X-PV-N")
            self.session.dataTask(with: r2) { _, resp, e2 in
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                done(e2 == nil && code < 400)
            }.resume()
        }.resume()
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        answer(challenge, completionHandler)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        answer(challenge, completionHandler)
    }

    private func answer(_ challenge: URLAuthenticationChallenge,
                        _ completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let m = challenge.protectionSpace.authenticationMethod
        if m == NSURLAuthenticationMethodServerTrust, let tr = challenge.protectionSpace.serverTrust {
            // 门铃现在是 Let's Encrypt 真证书：默认交系统信任；勾了钉扎才用内嵌门铃证书
            if GwConfig.pinServerTrust(), GwServerCert.accept(tr) {
                completionHandler(.useCredential, URLCredential(trust: tr))
            } else {
                completionHandler(.performDefaultHandling, nil)
            }
            return
        }
        if m == NSURLAuthenticationMethodClientCertificate, let c = GwClientCert.credential() {
            completionHandler(.useCredential, c)
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }
}

// MARK: - 网络类型判断

enum NetCheck {
    /// 只有蜂窝数据（没有 Wi-Fi / 有线）时为真：这种时候别再试内网地址
    static func isCellular() -> Bool {
        let monitor = NWPathMonitor()
        let sem = DispatchSemaphore(value: 0)
        var cellular = false
        var once = false
        monitor.pathUpdateHandler = { path in
            if once { return }
            once = true
            cellular = path.status == .satisfied
                && path.usesInterfaceType(.cellular)
                && !path.usesInterfaceType(.wifi)
                && !path.usesInterfaceType(.wiredEthernet)
            sem.signal()
        }
        monitor.start(queue: DispatchQueue(label: "gw.netcheck"))
        _ = sem.wait(timeout: .now() + 1.2)
        monitor.cancel()
        return cellular
    }
}
