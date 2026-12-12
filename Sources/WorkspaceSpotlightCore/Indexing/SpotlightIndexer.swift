import AppKit
import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

public protocol SearchIndexer: Sendable {
    func index(
        entries: [WorkspaceEntry],
        staleIDs: [String],
        forEditor editorID: String,
        appURL: URL?
    ) async throws
    func touch(entry: WorkspaceEntry, appURL: URL?) async throws
    func clear(editorID: String) async throws
    func clearAll() async throws
}

public final class SpotlightIndexer: SearchIndexer, @unchecked Sendable {
    private let searchableIndex: CSSearchableIndex
    private let iconCacheLock = NSLock()
    private var iconPNGCache: [String: Data] = [:]

    public init(searchableIndex: CSSearchableIndex = .default()) {
        self.searchableIndex = searchableIndex
    }

    public static func domainIdentifier(for editorID: String) -> String {
        "blog.illusion.workspacespotlight.editor.\(editorID)"
    }

    public func index(
        entries: [WorkspaceEntry],
        staleIDs: [String],
        forEditor editorID: String,
        appURL: URL?
    ) async throws {
        guard CSSearchableIndex.isIndexingAvailable() else {
            NSLog("[WorkspaceSpotlight] CoreSpotlight indexing is not available on this system.")
            return
        }

        // Incremental deletion: only delete items that actually left the recent list,
        // preserving Spotlight's learned engagement ranking for still-active entries.
        if !staleIDs.isEmpty {
            try await deleteIdentifiers(staleIDs)
        }

        guard !entries.isEmpty else { return }

        let domain = Self.domainIdentifier(for: editorID)
        let iconData = appURL.flatMap { cachedIconPNG(forAppURL: $0) }
        let searchableItems = entries.enumerated().map { index, entry in
            makeSearchableItem(
                for: entry,
                rankIndex: index,
                domain: domain,
                iconData: iconData
            )
        }

        try await submitItems(searchableItems)
    }

    /// Re-indexes a single entry in-place with max rankingHint and fresh lastUsedDate
    /// right when the user opens it from Spotlight, reinforcing Top Hit learning.
    public func touch(entry: WorkspaceEntry, appURL: URL?) async throws {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        let domain = Self.domainIdentifier(for: entry.editorID)
        let iconData = appURL.flatMap { cachedIconPNG(forAppURL: $0) }
        let item = makeSearchableItem(
            for: entry,
            rankIndex: 0,
            domain: domain,
            iconData: iconData,
            overrideRankingHint: 100
        )
        try await submitItems([item])
    }

    public func clear(editorID: String) async throws {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        try await deleteDomain(Self.domainIdentifier(for: editorID))
    }

    public func clearAll() async throws {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            searchableIndex.deleteAllSearchableItems { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    private func submitItems(_ items: [CSSearchableItem]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            searchableIndex.indexSearchableItems(items) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    private func deleteIdentifiers(_ identifiers: [String]) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            searchableIndex.deleteSearchableItems(withIdentifiers: identifiers) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    private func deleteDomain(_ domain: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            searchableIndex.deleteSearchableItems(withDomainIdentifiers: [domain]) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }

    /// Computes a smooth 0–100 Spotlight rankingHint prioritizing the most recent workspaces.
    static func rankingHint(forRankIndex rankIndex: Int) -> Int {
        if rankIndex <= 0 { return 100 }
        if rankIndex < 5 { return 100 - rankIndex * 2 } // 98, 96, 94, 92
        return max(50, 92 - (rankIndex - 4))
    }

    func makeSearchableItem(
        for entry: WorkspaceEntry,
        rankIndex: Int,
        domain: String,
        iconData: Data?,
        overrideRankingHint: Int? = nil
    ) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .item)

        // Use pure project title for 100% exact-match lexical scoring against Finder folders;
        // the editor icon + subtitle clearly distinguish which editor opens the workspace.
        attributes.title = entry.title
        attributes.displayName = entry.title

        let badgeSuffix = entry.kind.badgeLabel.map { " [\($0)]" } ?? ""
        attributes.contentDescription = "\(entry.editorDisplayName)\(badgeSuffix) • \(entry.subtitle)"

        // High-weight alternate names: full editor-qualified name + short trigger prefixes
        // (e.g. "vs <project>", "code <project>", "zed <project>", "ws <project>").
        var alternates: [String] = [
            "\(entry.title) — \(entry.editorDisplayName)",
            "\(entry.editorDisplayName) \(entry.title)",
            "ws \(entry.title)"
        ]
        for prefix in entry.searchPrefixes {
            alternates.append("\(prefix) \(entry.title)")
        }
        attributes.alternateNames = PathUtilities.deduplicateKeywords(alternates)

        attributes.keywords = entry.keywords
        attributes.creator = entry.editorDisplayName
        attributes.rankingHint = NSNumber(value: overrideRankingHint ?? Self.rankingHint(forRankIndex: rankIndex))
        attributes.lastUsedDate = entry.lastOpened ?? Date()
        attributes.contentModificationDate = entry.lastOpened ?? Date()
        attributes.relatedUniqueIdentifier = entry.id

        if let iconData {
            attributes.thumbnailData = iconData
        }

        // Intentionally do NOT set `contentURL` to a local file:// folder path;
        // otherwise Spotlight may open the folder in Finder instead of routing back to our app.
        let item = CSSearchableItem(
            uniqueIdentifier: entry.id,
            domainIdentifier: domain,
            attributeSet: attributes
        )
        item.expirationDate = Date().addingTimeInterval(60 * 60 * 24 * 30)
        return item
    }

    /// Renders an editor's app icon into a compact 96x96 PNG suitable for `thumbnailData`
    /// (sandboxing prevents Spotlight UI from reading arbitrary `thumbnailURL` file paths).
    func cachedIconPNG(forAppURL appURL: URL, pixelSize: Int = 96) -> Data? {
        let key = "\(appURL.path)@\(pixelSize)"
        iconCacheLock.lock()
        if let cached = iconPNGCache[key] {
            iconCacheLock.unlock()
            return cached
        }
        iconCacheLock.unlock()

        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = NSSize(width: pixelSize, height: pixelSize)

        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
            return nil
        }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high

        icon.draw(
            in: NSRect(x: 0, y: 0, width: pixelSize, height: pixelSize),
            from: .zero,
            operation: .copy,
            fraction: 1.0
        )

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            return nil
        }

        iconCacheLock.lock()
        iconPNGCache[key] = pngData
        iconCacheLock.unlock()
        return pngData
    }
}
