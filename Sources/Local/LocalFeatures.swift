import Foundation

/// Compile-time boundary for personal local-only features (`Sources/Local/`).
///
/// Local builds (`./build.sh`, `./deploy.sh`) pass `-DFOCUS_LOCAL`; distributed builds
/// (`./scripts/release.sh`, `./scripts/publish.sh`) omit it so everything under
/// `Sources/Local/` is stripped at compile time and never ships to other users.
/// To graduate a local feature to other users later, move it out of `Sources/Local/`,
/// remove the `#if FOCUS_LOCAL` guards, and wire it behind a `FocusModule` opt-in.
enum LocalFeatures {
    static var isCompiledIn: Bool {
        #if FOCUS_LOCAL
        true
        #else
        false
        #endif
    }

    /// False in `FOCUS_SANDBOX=1` runs (`./scripts/test-fresh-user.sh`) so fresh-user testing
    /// matches the distributed app even when run from the local `.build/app.noindex/Focus.app`.
    static var isEnabled: Bool {
        #if FOCUS_LOCAL
        ProcessInfo.processInfo.environment["FOCUS_SANDBOX"] != "1"
        #else
        false
        #endif
    }
}
