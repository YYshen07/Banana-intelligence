import SafariServices

enum SafariExtensionSupport {
    static let extensionIdentifier = "com.yanyu.banana-intelligence.SafariExtension"

    static func openPreferences() {
        SFSafariApplication.showPreferencesForExtension(withIdentifier: extensionIdentifier) { _ in }
    }
}
