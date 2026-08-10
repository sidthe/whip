import Foundation

extension String {
    /// `~/.claude/loop.md` rather than `/Users/someone/.claude/loop.md`.
    ///
    /// Every path Whip displays lives under the user's home directory, so the
    /// absolute form spends its first component telling the reader their own
    /// account name — and carries it into screenshots, screen shares and bug
    /// reports, where it is the one part of the string nobody needed.
    ///
    /// Only a whole leading path component is replaced: `/Users/samantha` must
    /// not be abbreviated for a user named `sam`.
    func abbreviatingHomeDirectory(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String {
        let prefix = home.path
        guard prefix != "/" else { return self }
        if self == prefix { return "~" }
        guard hasPrefix(prefix + "/") else { return self }
        return "~" + dropFirst(prefix.count)
    }
}
