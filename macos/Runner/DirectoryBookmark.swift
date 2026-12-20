//
//  DirectoryBookmark.swift
//  Runner
//
//  Created by Jop Knaapen on 15/11/2025.
//

import Foundation
import AppKit
import FlutterMacOS

/// Security-scoped bookmarks: how the sandboxed app gets back into a file or
/// folder the user picked in an earlier launch. The picker's grant lasts only
/// as long as the process that showed it; a bookmark made while it holds can
/// be opened again by every later launch.
///
/// Opens are counted per path: the same folder can be open for the downloads
/// and for a film played from it, and closing one must not close the other.
final class SecurityScopedBookmarks {
    static let shared = SecurityScopedBookmarks()

    private var opened = [String: (url: URL, count: Int, started: Bool)]()

    /// A bookmark for [url], which this launch can read.
    func bookmark(for url: URL) throws -> Data {
        try url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
    }

    /// Opens [data] for reading. Returns where it points now and, when the
    /// bookmark had gone stale (moved, renamed, a new volume id), a fresh one
    /// to keep instead.
    func open(_ data: Data) throws -> (path: String, refreshed: Data?) {
        var isStale = false
        let url = try URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        let path = url.path
        if let current = opened[path] {
            opened[path] = (current.url, current.count + 1, current.started)
        } else {
            let started = url.startAccessingSecurityScopedResource()
            if !started {
                // Still handed back: a path the sandbox lets in anyway (the
                // app's own container, Movies) needs no scope.
                print("Failed to start security scope for \(path).")
            }
            opened[path] = (url, 1, started)
        }
        // Refreshed while it is open: a stale bookmark can only be made again
        // from a URL the app may read.
        let refreshed = isStale ? try? bookmark(for: url) : nil
        return (path, refreshed)
    }

    func close(_ path: String) {
        guard let current = opened[path] else { return }
        if current.count > 1 {
            opened[path] = (current.url, current.count - 1, current.started)
            return
        }
        if current.started { current.url.stopAccessingSecurityScopedResource() }
        opened.removeValue(forKey: path)
    }
}

class DirectoryBookmarkImplementation: DirectoryBookmark {
    private let bookmarks = SecurityScopedBookmarks.shared

    /// The path each kept folder was opened at, by key.
    private var activatedPaths = [String: String]()

    func saveDirectory(key: String, path: String) throws {
        let bookmark = try bookmarks.bookmark(for: URL(fileURLWithPath: path))
        UserDefaults.standard.set(bookmark, forKey: key)
    }

    func resolveDirectory(key: String) throws -> String? {
        guard let bookmarkData = UserDefaults.standard.data(forKey: key) else {
            return nil
        }
        // Opened once per key: asked again, the folder already open is
        // handed back rather than counted twice.
        if let path = activatedPaths[key] {
            return path
        }
        let opened = try bookmarks.open(bookmarkData)
        if let refreshed = opened.refreshed {
            UserDefaults.standard.set(refreshed, forKey: key)
        }
        activatedPaths[key] = opened.path
        return opened.path
    }

    func closeDirectory(key: String) throws {
        guard let path = activatedPaths.removeValue(forKey: key) else {
            return
        }
        bookmarks.close(path)
    }

    func createBookmark(path: String) throws -> FlutterStandardTypedData {
        FlutterStandardTypedData(bytes: try bookmarks.bookmark(for: URL(fileURLWithPath: path)))
    }

    func openBookmark(bookmark: FlutterStandardTypedData) throws -> OpenedBookmark {
        let opened = try bookmarks.open(bookmark.data)
        return OpenedBookmark(
            path: opened.path,
            refreshed: opened.refreshed.map { FlutterStandardTypedData(bytes: $0) }
        )
    }

    func closeBookmark(path: String) throws {
        bookmarks.close(path)
    }
}
