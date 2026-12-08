import UIKit

/// Firmaya özel tüm değerler burada; kodun geri kalanı yalnızca bu dosyayı okur.
enum AppConfig {
    static let baseURL = URL(string: "{{BASE_URL}}")!
    static let allowedHosts: [String] = [{{ALLOWED_HOSTS_SWIFT}}]
    static let primaryColor = UIColor(hex: "{{PRIMARY_COLOR}}")
    static let pullToRefresh = {{FEATURE_PULL_TO_REFRESH}}
    static let fileDownload = {{FEATURE_FILE_DOWNLOAD}}
    static let push = {{FEATURE_PUSH}}
}

extension UIColor {
    convenience init(hex: String) {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0
        self.init(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}
