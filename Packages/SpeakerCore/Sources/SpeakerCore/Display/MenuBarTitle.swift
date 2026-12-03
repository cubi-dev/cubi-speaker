/// The optional song title beside the menu bar icon.
public enum MenuBarTitle {
    /// At most `maxCharacters` grapheme clusters, then an ellipsis. An emoji family counts as
    /// one character, not as its scalars or code units.
    public static func truncate(_ title: String, maxCharacters: Int = 24) -> String {
        let limit = max(0, maxCharacters)
        guard title.count > limit else { return title }
        return String(title.prefix(limit)) + "…"
    }
}
