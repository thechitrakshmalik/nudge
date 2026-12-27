import Foundation

/// Which Apple push service the token this build receives belongs to.
///
/// This used to be decided by `#if DEBUG` — a fact about how the app was
/// *built* standing in for a fact about how it was *signed*. The two usually
/// agree, and for the App Store build they always do, so it worked for a
/// while. It is still wrong, and on 27 December it cost a phone its push:
/// a Release build signed with a development certificate receives a sandbox
/// token and reported itself as production. The server sent that token to
/// Apple's production gateway, Apple answered BadDeviceToken, and the server
/// pruned the row as dead. Push then stopped with nothing to see: the phone
/// simply had no address on file any more, and the only hint was questions
/// arriving with `delivered: 0`.
///
/// The signing profile is embedded in the bundle, in every configuration and
/// in the App Store build too, and it carries the answer outright. Read it
/// rather than inferring it.
enum ApnsEnvironment {
    /// What the app reports to the server alongside its token.
    ///
    /// Resolved once: the bundle cannot change while the app is running.
    static let current: String = fromProvisioningProfile() ?? fallback

    /// `aps-environment` from `embedded.mobileprovision`, translated to the
    /// server's spelling, or nil if the profile cannot be read.
    ///
    /// The file is a CMS signature wrapping a plist. Verifying that signature
    /// is not the point: the bundle around it is already signed and a
    /// tampered one would not launch, so the plist is simply located inside.
    private static func fromProvisioningProfile() -> String? {
        guard
            let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
            let data = try? Data(contentsOf: url),
            let opening = data.range(of: Data("<plist".utf8)),
            let closing = data.range(
                of: Data("</plist>".utf8),
                in: opening.lowerBound..<data.endIndex
            )
        else { return nil }

        guard
            let parsed = try? PropertyListSerialization.propertyList(
                from: data[opening.lowerBound..<closing.upperBound],
                format: nil
            ) as? [String: Any],
            let entitlements = parsed["Entitlements"] as? [String: Any],
            let aps = entitlements["aps-environment"] as? String
        else { return nil }

        // Apple writes "development"; the server's column says "sandbox".
        return aps == "development" ? "sandbox" : "production"
    }

    /// Only reached when the profile is missing or unreadable.
    ///
    /// The build type is a worse answer than the profile, but it is the
    /// answer this gave before, so falling back to it cannot make anything
    /// worse than it already was — and guessing the other way could.
    private static var fallback: String {
        #if DEBUG
        return "sandbox"
        #else
        return "production"
        #endif
    }
}
