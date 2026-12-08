import UIKit
import WebKit

final class WebViewController: UIViewController, WKNavigationDelegate {
    private let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = AppConfig.primaryColor
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        if AppConfig.pullToRefresh {
            let rc = UIRefreshControl()
            rc.addTarget(self, action: #selector(reload), for: .valueChanged)
            webView.scrollView.refreshControl = rc
        }
        webView.load(URLRequest(url: AppConfig.baseURL))
    }

    @objc private func reload() { webView.reload() }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.scrollView.refreshControl?.endRefreshing()
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, let host = url.host else { return decisionHandler(.allow) }
        if AppConfig.allowedHosts.contains(where: { host == $0 || host.hasSuffix("." + $0) }) {
            return decisionHandler(.allow)
        }
        UIApplication.shared.open(url)   // izinli olmayan alan adları Safari'de açılır
        decisionHandler(.cancel)
    }
}
