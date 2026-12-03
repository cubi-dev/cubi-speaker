import Foundation

/// One `<item>` from Shairport Sync's metadata pipe.
public struct MetadataItem: Equatable, Sendable {
    public let type: FourCC
    public let code: FourCC
    /// The decoded `<data>` payload, or nil when the item has no `<data>` element.
    public let data: Data?

    public init(type: FourCC, code: FourCC, data: Data?) {
        self.type = type
        self.code = code
        self.data = data
    }
}

/// Splits the metadata pipe's byte stream into items, however the bytes arrive in chunks.
///
/// Each item is read from the last `<item>` before a `</item>`, so the start of an item that a
/// crashed writer never finished is skipped. A buffer that grows past 4 MB without a complete item
/// is dropped, which bounds memory if the stream is garbage.
public struct MetadataStreamParser: Sendable {
    private static let maxBufferBytes = 4 * 1024 * 1024
    private static let itemOpen = Data("<item>".utf8)
    private static let itemClose = Data("</item>".utf8)

    private var buffer = Data()
    /// Bytes at the front of `buffer` already searched for `</item>`, so a large item arriving in
    /// many chunks is not rescanned from the start on every feed.
    private var searchedBytes = 0

    public init() {}

    public mutating func feed(_ chunk: Data) -> [MetadataItem] {
        buffer.append(chunk)
        var items: [MetadataItem] = []
        var consumed = buffer.startIndex
        var searchFrom = buffer.startIndex + searchedBytes

        while let close = buffer.range(of: Self.itemClose, in: searchFrom..<buffer.endIndex) {
            if let open = buffer.range(of: Self.itemOpen, options: .backwards,
                                       in: consumed..<close.lowerBound),
               let item = Self.parseItem(buffer[open.upperBound..<close.lowerBound]) {
                items.append(item)
            }
            consumed = close.upperBound
            searchFrom = consumed
        }

        buffer.removeSubrange(buffer.startIndex..<consumed)
        if buffer.count > Self.maxBufferBytes {
            buffer.removeAll()
        }
        // The last few bytes may be the start of a `</item>` split across chunks.
        searchedBytes = max(0, buffer.count - (Self.itemClose.count - 1))
        return items
    }

    /// Reads `<type>`, `<code>`, and the optional base64 `<data>` from the bytes inside one item.
    private static func parseItem(_ body: Data) -> MetadataItem? {
        guard let typeHex = element("type", in: body), let type = FourCC(hex: typeHex),
              let codeHex = element("code", in: body), let code = FourCC(hex: codeHex)
        else { return nil }

        var data: Data?
        if let start = body.range(of: Data("<data".utf8)),
           let tagEnd = body.range(of: Data(">".utf8), in: start.upperBound..<body.endIndex),
           let end = body.range(of: Data("</data>".utf8), in: tagEnd.upperBound..<body.endIndex) {
            data = Data(base64Encoded: body[tagEnd.upperBound..<end.lowerBound],
                        options: .ignoreUnknownCharacters)
        }
        return MetadataItem(type: type, code: code, data: data)
    }

    /// The text between `<name>` and `</name>`.
    private static func element(_ name: String, in body: Data) -> String? {
        guard let open = body.range(of: Data("<\(name)>".utf8)),
              let close = body.range(of: Data("</\(name)>".utf8), in: open.upperBound..<body.endIndex)
        else { return nil }
        return String(decoding: body[open.upperBound..<close.lowerBound], as: UTF8.self)
    }
}
