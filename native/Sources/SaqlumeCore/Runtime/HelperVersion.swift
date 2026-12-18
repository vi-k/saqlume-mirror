#if os(Linux)
import CSaqlumeLinux
#endif
import Foundation

/// The helper's version: one number for the helper and the application,
/// because they ship together. macOS reads it from the bundle; Linux has
/// none and takes the one the build was given (`saqlume_version`, task 110).
enum HelperVersion {
    static func of(_ bundle: Bundle) -> String? {
        #if os(Linux)
        String(cString: saqlume_version())
        #else
        bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        #endif
    }
}
