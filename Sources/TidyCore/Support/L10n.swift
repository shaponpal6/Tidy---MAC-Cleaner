import Foundation

extension String {
    /// The translation of this English text from the app's Localizable.strings,
    /// or the text itself when there is none (and always in tests).
    public var tr: String { Bundle.main.localizedString(forKey: self, value: self, table: nil) }
}

/// The English plural "s". Empty in Bengali, which does not need one.
public func plural(_ count: Int) -> String {
    count == 1 || Bundle.main.preferredLocalizations.first == "bn" ? "" : "s"
}
