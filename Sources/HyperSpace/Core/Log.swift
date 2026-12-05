import Foundation
import os

// Written out, not read from the bundle: run with `swift run` there is no bundle id, and the
// lines must still reach the same `log stream --predicate 'subsystem == …'` as the app's.
let log = Logger(subsystem: "com.alessandrorebosio.HyperSpace", category: "app")

enum AppInfo {
    /// The app's version; "dev" when run outside the bundle (`swift run`).
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
}
