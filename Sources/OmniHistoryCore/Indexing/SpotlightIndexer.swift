import AppKit
import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

public struct IndexContext: Sendable {
    public let sourceID: String
    public let appURL: URL?
    public let bundledIconName: String?
    public let isMissingBinary: Bool

    public init(
        sourceID: String,
        appURL: URL?,
        bundledIconName: String?,
        isMissingBinary: Bool
    ) {
        self.sourceID = sourceID
        self.appURL = appURL
        self.bundledIconName = bundledIconName
        self.isMissingBinary = isMissingBinary
    }
}

public protocol SearchIndexer: Sendable {
    func index(
        entries: [HistoryEntry],
        staleIDs: [String],
        context: IndexContext
    ) async throws
    func touch(entry: HistoryEntry, context: IndexContext) async throws
    func clear(sourceID: String) async throws
    func clearAll() async throws
}

public final class SpotlightIndexer: SearchIndexer, @unchecked Sendable {
    private let searchableIndex: CSSearchableIndex
    private let iconCacheLock = NSLock()
    private var iconPNGCache: [String: Data] = [:]

    public init(searchableIndex: CSSearchableIndex = .default()) {
        self.searchableIndex = searchableIndex
    }

    public static func domainIdentifier(for sourceID: String) -> String {
        "blog.illusion.omnihistory.source.\(sourceID)"
    }

    public func index(
        entries: [HistoryEntry],
        staleIDs: [String],
        context: IndexContext
    ) async throws {
        guard CSSearchableIndex.isIndexingAvailable() else {
            NSLog("[OmniHistory] CoreSpotlight indexing is not available on this system.")
            return
        }

        if !staleIDs.isEmpty {
            try await deleteIdentifiers(staleIDs)
        }

        guard !entries.isEmpty else { return }

        let domain = Self.domainIdentifier(for: context.sourceID)
        let iconData = resolveIconPNG(appURL: context.appURL, bundledIconName: context.bundledIconName)
        let searchableItems = entries.enumerated().map { index, entry in
            makeSearchableItem(
                for: entry,
                rankIndex: index,
                domain: domain,
                iconData: iconData,
                isMissingBinary: context.isMissingBinary
            )
        }

        try await submitItems(searchableItems)
    }

    public func touch(entry: HistoryEntry, context: IndexContext) async throws {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        let domain = Self.domainIdentifier(for: entry.sourceID)
        let iconData = resolveIconPNG(appURL: context.appURL, bundledIconName: context.bundledIconName)
        let item = makeSearchableItem(
            for: entry,
            rankIndex: 0,
            domain: domain,
            iconData: iconData,
            isMissingBinary: context.isMissingBinary,
            overrideRankingHint: entry.category.rankingRange.upperBound
        )
        try await submitItems([item])
    }

    public func clear(sourceID: String) async throws {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        try await deleteDomain(Self.domainIdentifier(for: sourceID))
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

    /// Computes a category-tiered 0–100 Spotlight rankingHint:
    /// Editors (80–100) > SSH Hosts (75–95) > Coding Agent sessions (60–85).
    static func rankingHint(for category: SourceCategory, rankIndex: Int) -> Int {
        let range = category.rankingRange
        if rankIndex <= 0 { return range.upperBound }
        let span = range.upperBound - range.lowerBound
        if rankIndex < 5 {
            return max(range.lowerBound, range.upperBound - rankIndex * 2)
        }
        let step = min(span, 8 + (rankIndex - 4))
        return max(range.lowerBound, range.upperBound - step)
    }

    func makeSearchableItem(
        for entry: HistoryEntry,
        rankIndex: Int,
        domain: String,
        iconData: Data?,
        isMissingBinary: Bool,
        overrideRankingHint: Int? = nil
    ) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .item)

        // Pure title for exact-match scoring in Spotlight
        attributes.title = entry.title
        attributes.displayName = entry.title

        var badges: [String] = []
        if let kindBadge = entry.kind.badgeLabel {
            badges.append("[\(kindBadge)]")
        }
        if isMissingBinary {
            let missingTag = L10n.string("spotlight.missing_binary_badge", fallback: "App/CLI Missing")
            badges.append("[\(missingTag)]")
        }
        let badgePrefix = badges.isEmpty ? "" : " " + badges.joined(separator: " ")
        attributes.contentDescription = "\(entry.sourceDisplayName)\(badgePrefix) • \(entry.subtitle)"

        var alternates: [String] = [
            "\(entry.title) — \(entry.sourceDisplayName)",
            "\(entry.sourceDisplayName) \(entry.title)",
            "ws \(entry.title)"
        ]
        for prefix in entry.searchPrefixes {
            alternates.append("\(prefix) \(entry.title)")
        }
        attributes.alternateNames = PathUtilities.deduplicateKeywords(alternates)

        attributes.keywords = entry.keywords
        attributes.creator = entry.sourceDisplayName
        let hint = overrideRankingHint ?? Self.rankingHint(for: entry.category, rankIndex: rankIndex)
        attributes.rankingHint = NSNumber(value: hint)
        attributes.lastUsedDate = entry.lastOpened ?? Date()
        attributes.contentModificationDate = entry.lastOpened ?? Date()
        attributes.relatedUniqueIdentifier = entry.id

        if let iconData {
            attributes.thumbnailData = iconData
        }

        let item = CSSearchableItem(
            uniqueIdentifier: entry.id,
            domainIdentifier: domain,
            attributeSet: attributes
        )
        item.expirationDate = Date().addingTimeInterval(60 * 60 * 24 * 30)
        return item
    }

    public func resolveIconImage(appURL: URL?, bundledIconName: String?) -> NSImage? {
        if let appURL, FileManager.default.fileExists(atPath: appURL.path) {
            return NSWorkspace.shared.icon(forFile: appURL.path)
        }
        if let bundledIconName, let url = bundledIconURL(named: bundledIconName) {
            return NSImage(contentsOf: url)
        }
        return nil
    }

    func resolveIconPNG(appURL: URL?, bundledIconName: String?, pixelSize: Int = 96) -> Data? {
        if let appURL, FileManager.default.fileExists(atPath: appURL.path) {
            return cachedAppIconPNG(forAppURL: appURL, pixelSize: pixelSize)
        }
        if let bundledIconName {
            return cachedBundledIconPNG(named: bundledIconName)
        }
        return nil
    }

    private func bundledIconURL(named name: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Icons") {
            return url
        }
        if let url = Bundle.main.url(forResource: name, withExtension: "png") {
            return url
        }
        return nil
    }

    private func cachedBundledIconPNG(named name: String) -> Data? {
        let key = "bundled::\(name)"
        iconCacheLock.lock()
        if let cached = iconPNGCache[key] {
            iconCacheLock.unlock()
            return cached
        }
        iconCacheLock.unlock()

        guard let url = bundledIconURL(named: name),
              let data = try? Data(contentsOf: url) else {
            return nil
        }

        iconCacheLock.lock()
        iconPNGCache[key] = data
        iconCacheLock.unlock()
        return data
    }

    private func cachedAppIconPNG(forAppURL appURL: URL, pixelSize: Int) -> Data? {
        let key = "app::\(appURL.path)@\(pixelSize)"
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
