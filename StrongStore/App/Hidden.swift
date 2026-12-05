import Foundation

/// XOR obfuscation for URLs embedded in the binary (not encryption).
enum Hidden {
    private static let key: [UInt8] = Array("Gh^[DgH".utf8)

    static func decode(_ bytes: [UInt8]) -> String {
        String(decoding: bytes.enumerated().map { $0.element ^ key[$0.offset % key.count] }, as: UTF8.self)
    }
}
