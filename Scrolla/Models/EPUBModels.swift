import Foundation

/// Parsed metadata from an EPUB's OPF package document.
struct EPUBMetadata: Sendable, Codable {
    var title: String
    var author: String
    var description: String
    var language: String
    var coverRelativePath: String?
}

/// An item from the OPF `<manifest>`.
struct EPUBManifestItem: Sendable, Codable {
    let id: String
    let href: String
    let mediaType: String
    let properties: String?
}

/// A chapter in the EPUB spine, supporting both Original XHTML and Reflow plain paragraphs.
struct EPUBChapter: Identifiable, Sendable, Hashable {
    let id: String
    let index: Int
    let title: String
    let href: String
    let fileURL: URL
    var paragraphs: [String]
}

/// A recursive table-of-contents node (from EPUB 3 Nav or EPUB 2 NCX).
struct EPUBTOCItem: Identifiable, Sendable, Codable, Hashable {
    let id: String
    let title: String
    let href: String
    let spineIndex: Int?
    var children: [EPUBTOCItem]

    init(
        id: String = UUID().uuidString,
        title: String,
        href: String,
        spineIndex: Int? = nil,
        children: [EPUBTOCItem] = []
    ) {
        self.id = id
        self.title = title
        self.href = href
        self.spineIndex = spineIndex
        self.children = children
    }
}

/// Complete in-memory representation of a parsed EPUB directory.
struct ParsedEPUB: Sendable {
    let rootDirectory: URL
    let opfDirectory: URL
    let metadata: EPUBMetadata
    let chapters: [EPUBChapter]
    let toc: [EPUBTOCItem]
}
