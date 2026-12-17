import Foundation

/// Whether a release tag such as "v1.2.0" names a newer version than `current`, such as "1.1.0".
public func isNewer(tag: String, than current: String) -> Bool {
    let tag = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
    return tag.compare(current, options: .numeric) == .orderedDescending
}
