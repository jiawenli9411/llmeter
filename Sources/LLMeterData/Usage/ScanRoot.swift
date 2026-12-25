import Foundation

/// A directory to scan, paired with the home-relative path shown in
/// diagnostics (e.g. `~/.claude/projects`). The display path is
/// supplied by the repository, which knows the layout, so scanners
/// never have to derive it from an absolute path.
struct ScanRoot: Sendable {
    var url: URL
    var displayPath: String
}
