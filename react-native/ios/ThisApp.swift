// Which app this is, for the list of connected apps that the owner of the agent sees. The same file is in the packages for
// Swift, Flutter and React Native.
import Foundation

/// As the server takes it (`app` of `init-web-call`). `nil` on a Mac, where the package for Swift is only tested.
var thisApp: [String: String]? {
    #if os(iOS)
    return app(of: .main)
    #else
    return nil
    #endif
}

/// The name is the one under the icon, in the user's language.
func app(of bundle: Bundle) -> [String: String]? {
    guard let id = bundle.bundleIdentifier else { return nil }
    let said = { (key: String) in bundle.object(forInfoDictionaryKey: key) as? String }
    var app = ["platform": "ios", "id": id]
    app["name"] = said("CFBundleDisplayName") ?? said("CFBundleName")
    app["version"] = said("CFBundleShortVersionString")
    return app
}
