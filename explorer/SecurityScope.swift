//
//  SecurityScope.swift
//  explorer
//
//  Created by Martin Puškáč on 24/08/2025.
//

import Foundation

/// Simple session-scoped security access manager.
/// For production, persist bookmarks with URL.bookmarkData and resolve on next launch.
enum SecurityScope {
    private static var activeRoots: Set<URL> = []

    static func activate(for url: URL) -> Bool {
        var ok = url.startAccessingSecurityScopedResource()
        // If the URL is not security-scoped (non-sandbox build), this returns false; treat as ok.
        if !ok {
            // In non-sandbox runs this is fine.
            ok = true
        }
        if ok { activeRoots.insert(url) }
        return ok
    }

    static func deactivate(for url: URL) {
        if activeRoots.contains(url) {
            url.stopAccessingSecurityScopedResource()
            activeRoots.remove(url)
        }
    }

    static func isUnderAnyActiveRoot(_ url: URL) -> Bool {
        for root in activeRoots {
            if url.standardizedFileURL.path.hasPrefix(root.standardizedFileURL.path) { return true }
        }
        return false
    }
}
