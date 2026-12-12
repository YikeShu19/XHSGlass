import Foundation

/// 保留对象键值对顺序的 JSON 值。对象不转换为 Dictionary，以免丢失重复键。
public indirect enum StrictJSONValue {
    case object([(String, StrictJSONValue)])
    case array([StrictJSONValue])
    case string(String)
    case number(String)
    case boolean(Bool)
    case null

    public var objectPairs: [(String, StrictJSONValue)]? {
        guard case let .object(pairs) = self else { return nil }
        return pairs
    }

    public var strictBoolean: Bool? {
        guard case let .boolean(value) = self else { return nil }
        return value
    }
}

public struct StrictJSONDocument {
    public let root: StrictJSONValue
    /// 已发现重复键的诊断路径；数量和单条路径长度均有上限。
    public let duplicateKeyPaths: [String]
    /// 独立于路径记录数量，确保达到上限后仍能确认存在重复键。
    public let hasDuplicateKeys: Bool
    /// 至少一条路径因长度或数量限制未被完整保存。
    public let duplicateKeyPathsTruncated: Bool
}

public enum StrictJSONError: Error, Equatable {
    case inputTooLarge
    case invalidUTF8
    case unexpectedEnd
    case unexpectedToken(Int)
    case invalidString(Int)
    case invalidNumber(Int)
    case trailingBytes(Int)
    case nestingLimitExceeded
    case invalidParserLimits
    case stringLimitExceeded
    case numberLimitExceeded
    case nodeLimitExceeded
}

/// 纯 Swift 严格 JSON 递归下降解析器。
/// 不依赖 JSONSerialization 将对象转换为字典，因此能够在解析时发现重复键。
public struct StrictJSONParser {
    public let maximumInputBytes: Int
    public let maximumNestingDepth: Int
    /// 单个JSON字符串令牌的最大字节数，包含引号与转义字符。
    public let maximumStringTokenBytes: Int
    /// 解析节点总数上限；对象键和值分别计数。
    public let maximumNodeCount: Int
    /// 单个数字令牌的最大字节数，包含符号、小数点和指数部分。
    public let maximumNumberTokenBytes: Int
    /// 最多保留的重复键路径条数；不影响重复键本身的检测。
    public let maximumDuplicateKeyPaths: Int
    /// 单条重复键路径的最大UTF-8字节数。
    public let maximumDuplicateKeyPathBytes: Int

    public init(maximumInputBytes: Int = 8 * 1024 * 1024,
                maximumNestingDepth: Int = 128,
                maximumStringTokenBytes: Int = 1024 * 1024,
                maximumNodeCount: Int = 100_000,
                maximumNumberTokenBytes: Int = 1024,
                maximumDuplicateKeyPaths: Int = 128,
                maximumDuplicateKeyPathBytes: Int = 4096) {
        self.maximumInputBytes = maximumInputBytes
        self.maximumNestingDepth = maximumNestingDepth
        self.maximumStringTokenBytes = maximumStringTokenBytes
        self.maximumNodeCount = maximumNodeCount
        self.maximumNumberTokenBytes = maximumNumberTokenBytes
        self.maximumDuplicateKeyPaths = maximumDuplicateKeyPaths
        self.maximumDuplicateKeyPathBytes = maximumDuplicateKeyPathBytes
    }

    public func parse(_ data: Data) throws -> StrictJSONDocument {
        guard maximumInputBytes >= 0, maximumNestingDepth >= 0,
              maximumStringTokenBytes >= 0, maximumNodeCount >= 0,
              maximumNumberTokenBytes >= 0, maximumDuplicateKeyPaths >= 0,
              maximumDuplicateKeyPathBytes >= 0 else {
            throw StrictJSONError.invalidParserLimits
        }
        guard data.count <= maximumInputBytes else { throw StrictJSONError.inputTooLarge }

        var scanner = Scanner(bytes: data,
                               maximumNestingDepth: maximumNestingDepth,
                               maximumStringTokenBytes: maximumStringTokenBytes,
                               maximumNodeCount: maximumNodeCount,
                               maximumNumberTokenBytes: maximumNumberTokenBytes,
                               maximumDuplicateKeyPaths: maximumDuplicateKeyPaths,
                               maximumDuplicateKeyPathBytes: maximumDuplicateKeyPathBytes)
        var path: [Scanner.PathComponent] = []
        let root = try scanner.parseValue(path: &path, depth: 0)
        scanner.skipWhitespace()
        guard scanner.isAtEnd else { throw StrictJSONError.trailingBytes(scanner.offset) }
        return StrictJSONDocument(root: root,
                                  duplicateKeyPaths: scanner.duplicateKeyPaths,
                                  hasDuplicateKeys: scanner.hasDuplicateKeys,
                                  duplicateKeyPathsTruncated: scanner.duplicateKeyPathsTruncated)
    }

    private struct Scanner {
        let bytes: Data
        let maximumNestingDepth: Int
        let maximumStringTokenBytes: Int
        let maximumNodeCount: Int
        let maximumNumberTokenBytes: Int
        let maximumDuplicateKeyPaths: Int
        let maximumDuplicateKeyPathBytes: Int
        var offset = 0
        var nodeCount = 0
        var duplicateKeyPaths: [String] = []
        var hasDuplicateKeys = false
        var duplicateKeyPathsTruncated = false

        /// 以 UTF-8 字节而非 Swift String 的规范等价语义比较对象键。
        /// String 值复制通常共享底层存储，避免为每个键另建一份 Data 字节缓冲区。
        private struct UTF8Key: Hashable {
            let value: String

            static func == (lhs: UTF8Key, rhs: UTF8Key) -> Bool {
                lhs.value.utf8.elementsEqual(rhs.value.utf8)
            }

            func hash(into hasher: inout Hasher) {
                let bytes = value.utf8
                hasher.combine(bytes.count)
                for byte in bytes { hasher.combine(byte) }
            }
        }

        enum PathComponent {
            case key(String)
            case index(Int)
        }

        var isAtEnd: Bool { offset >= bytes.count }

        mutating func skipWhitespace() {
            while offset < bytes.count {
                switch bytes[offset] {
                case 0x20, 0x09, 0x0A, 0x0D: offset += 1
                default: return
                }
            }
        }

        mutating func parseValue(path: inout [PathComponent], depth: Int) throws -> StrictJSONValue {
            guard depth <= maximumNestingDepth else { throw StrictJSONError.nestingLimitExceeded }
            skipWhitespace()
            guard offset < bytes.count else { throw StrictJSONError.unexpectedEnd }
            try consumeNode()

            switch bytes[offset] {
            case 0x7B:
                guard depth < maximumNestingDepth else { throw StrictJSONError.nestingLimitExceeded }
                return try parseObject(path: &path, depth: depth + 1)
            case 0x5B:
                guard depth < maximumNestingDepth else { throw StrictJSONError.nestingLimitExceeded }
                return try parseArray(path: &path, depth: depth + 1)
            case 0x22: return .string(try parseString())
            case 0x74:
                try consumeLiteral("true")
                return .boolean(true)
            case 0x66:
                try consumeLiteral("false")
                return .boolean(false)
            case 0x6E:
                try consumeLiteral("null")
                return .null
            case 0x2D, 0x30...0x39:
                return .number(try parseNumber())
            default:
                throw StrictJSONError.unexpectedToken(offset)
            }
        }

        mutating func parseObject(path: inout [PathComponent], depth: Int) throws -> StrictJSONValue {
            offset += 1
            skipWhitespace()
            var pairs: [(String, StrictJSONValue)] = []
            var seen = Set<UTF8Key>()
            var hasPromotedKeySet = false
            let smallObjectKeyThreshold = 8

            if consumeIf(0x7D) { return .object(pairs) }

            while true {
                skipWhitespace()
                guard offset < bytes.count, bytes[offset] == 0x22 else {
                    throw StrictJSONError.unexpectedToken(offset)
                }
                try consumeNode()
                let key = try parseString()
                let isDuplicate: Bool
                if hasPromotedKeySet {
                    isDuplicate = !seen.insert(UTF8Key(value: key)).inserted
                } else if pairs.contains(where: { $0.0.utf8.elementsEqual(key.utf8) }) {
                    // 小对象直接检查已有键，避免为每个只有少量键的对象分配哈希表。
                    isDuplicate = true
                } else if pairs.count >= smallObjectKeyThreshold {
                    // 键数超过小对象阈值后再建立集合，后续查重保持近似 O(1)。
                    seen.reserveCapacity(pairs.count + 1)
                    for pair in pairs {
                        seen.insert(UTF8Key(value: pair.0))
                    }
                    hasPromotedKeySet = true
                    isDuplicate = !seen.insert(UTF8Key(value: key)).inserted
                } else {
                    isDuplicate = false
                }
                if isDuplicate {
                    recordDuplicateKey(path: path, key: key)
                }

                skipWhitespace()
                guard consumeIf(0x3A) else { throw StrictJSONError.unexpectedToken(offset) }
                path.append(.key(key))
                let value = try parseValue(path: &path, depth: depth)
                path.removeLast()
                pairs.append((key, value))

                skipWhitespace()
                if consumeIf(0x7D) { break }
                guard consumeIf(0x2C) else { throw StrictJSONError.unexpectedToken(offset) }
            }
            return .object(pairs)
        }

        mutating func parseArray(path: inout [PathComponent], depth: Int) throws -> StrictJSONValue {
            offset += 1
            skipWhitespace()
            var values: [StrictJSONValue] = []
            if consumeIf(0x5D) { return .array(values) }

            while true {
                path.append(.index(values.count))
                let value = try parseValue(path: &path, depth: depth)
                path.removeLast()
                values.append(value)
                skipWhitespace()
                if consumeIf(0x5D) { break }
                guard consumeIf(0x2C) else { throw StrictJSONError.unexpectedToken(offset) }
            }
            return .array(values)
        }

        mutating func parseString() throws -> String {
            let start = offset
            guard consumeIf(0x22) else { throw StrictJSONError.invalidString(offset) }

            while offset < bytes.count {
                let byte = bytes[offset]
                if byte == 0x22 {
                    offset += 1
                    guard offset - start <= maximumStringTokenBytes else {
                        throw StrictJSONError.stringLimitExceeded
                    }
                    // 在解析器内部直接解码，避免每个字符串都创建校验用 String 和 Foundation JSON 对象。
                    return try decodeString(from: start, to: offset)
                }
                if byte < 0x20 { throw StrictJSONError.invalidString(offset) }
                if byte == 0x5C {
                    offset += 1
                    guard offset < bytes.count else { throw StrictJSONError.unexpectedEnd }
                    let escape = bytes[offset]
                    if escape == 0x75 {
                        guard offset + 4 < bytes.count else { throw StrictJSONError.unexpectedEnd }
                        let codeUnit = try parseHexCodeUnit(at: offset + 1)
                        offset += 5
                        if (0xD800...0xDBFF).contains(codeUnit) {
                            // 高代理项必须紧跟一个低代理项，不能跨越其他字符。
                            guard offset + 5 < bytes.count,
                                  bytes[offset] == 0x5C, bytes[offset + 1] == 0x75 else {
                                throw StrictJSONError.invalidString(offset)
                            }
                            let low = try parseHexCodeUnit(at: offset + 2)
                            guard (0xDC00...0xDFFF).contains(low) else {
                                throw StrictJSONError.invalidString(offset)
                            }
                            offset += 6
                        } else if (0xDC00...0xDFFF).contains(codeUnit) {
                            // 不允许没有前导高代理项的孤立低代理项。
                            throw StrictJSONError.invalidString(offset - 5)
                        }
                    } else {
                        guard [0x22, 0x5C, 0x2F, 0x62, 0x66, 0x6E, 0x72, 0x74].contains(escape) else {
                            throw StrictJSONError.invalidString(offset)
                        }
                        offset += 1
                    }
                } else {
                    offset += 1
                }
                if offset - start > maximumStringTokenBytes {
                    throw StrictJSONError.stringLimitExceeded
                }
            }
            throw StrictJSONError.unexpectedEnd
        }

        /// 将已完成结构扫描的 JSON 字符串令牌直接解码为 Unicode 标量。
        /// 同时验证原始 UTF-8，避免为校验额外创建临时 String。
        func decodeString(from start: Int, to end: Int) throws -> String {
            var decoded = ""
            var index = start + 1
            let contentEnd = end - 1

            while index < contentEnd {
                let byte = bytes[index]
                if byte == 0x5C {
                    index += 1
                    guard index < contentEnd else { throw StrictJSONError.invalidString(index) }
                    switch bytes[index] {
                    case 0x22: decoded.unicodeScalars.append(Unicode.Scalar(0x22)!); index += 1
                    case 0x5C: decoded.unicodeScalars.append(Unicode.Scalar(0x5C)!); index += 1
                    case 0x2F: decoded.unicodeScalars.append(Unicode.Scalar(0x2F)!); index += 1
                    case 0x62: decoded.unicodeScalars.append(Unicode.Scalar(0x08)!); index += 1
                    case 0x66: decoded.unicodeScalars.append(Unicode.Scalar(0x0C)!); index += 1
                    case 0x6E: decoded.unicodeScalars.append(Unicode.Scalar(0x0A)!); index += 1
                    case 0x72: decoded.unicodeScalars.append(Unicode.Scalar(0x0D)!); index += 1
                    case 0x74: decoded.unicodeScalars.append(Unicode.Scalar(0x09)!); index += 1
                    case 0x75:
                        let first = try parseHexCodeUnit(at: index + 1)
                        index += 5
                        let scalarValue: UInt32
                        if (0xD800...0xDBFF).contains(first) {
                            guard index + 5 < contentEnd,
                                  bytes[index] == 0x5C, bytes[index + 1] == 0x75 else {
                                throw StrictJSONError.invalidString(index)
                            }
                            let second = try parseHexCodeUnit(at: index + 2)
                            guard (0xDC00...0xDFFF).contains(second) else {
                                throw StrictJSONError.invalidString(index)
                            }
                            scalarValue = 0x10000
                                + (UInt32(first - 0xD800) << 10)
                                + UInt32(second - 0xDC00)
                            index += 6
                        } else if (0xDC00...0xDFFF).contains(first) {
                            throw StrictJSONError.invalidString(index - 5)
                        } else {
                            scalarValue = UInt32(first)
                        }
                        guard let scalar = Unicode.Scalar(scalarValue) else {
                            throw StrictJSONError.invalidString(index)
                        }
                        decoded.unicodeScalars.append(scalar)
                    default:
                        throw StrictJSONError.invalidString(index)
                    }
                    continue
                }

                if byte < 0x80 {
                    decoded.unicodeScalars.append(Unicode.Scalar(UInt32(byte))!)
                    index += 1
                    continue
                }

                let length: Int
                var scalarValue: UInt32
                switch byte {
                case 0xC2...0xDF:
                    length = 2
                    scalarValue = UInt32(byte & 0x1F)
                case 0xE0...0xEF:
                    length = 3
                    scalarValue = UInt32(byte & 0x0F)
                case 0xF0...0xF4:
                    length = 4
                    scalarValue = UInt32(byte & 0x07)
                default:
                    throw StrictJSONError.invalidUTF8
                }

                guard index + length <= contentEnd else {
                    throw StrictJSONError.invalidUTF8
                }
                let second = bytes[index + 1]
                guard (0x80...0xBF).contains(second),
                      !(byte == 0xE0 && second < 0xA0),
                      !(byte == 0xED && second > 0x9F),
                      !(byte == 0xF0 && second < 0x90),
                      !(byte == 0xF4 && second > 0x8F) else {
                    throw StrictJSONError.invalidUTF8
                }
                scalarValue = (scalarValue << 6) | UInt32(second & 0x3F)

                if length >= 3 {
                    let third = bytes[index + 2]
                    guard (0x80...0xBF).contains(third) else {
                        throw StrictJSONError.invalidUTF8
                    }
                    scalarValue = (scalarValue << 6) | UInt32(third & 0x3F)
                }
                if length == 4 {
                    let fourth = bytes[index + 3]
                    guard (0x80...0xBF).contains(fourth) else {
                        throw StrictJSONError.invalidUTF8
                    }
                    scalarValue = (scalarValue << 6) | UInt32(fourth & 0x3F)
                }

                guard let scalar = Unicode.Scalar(scalarValue) else {
                    throw StrictJSONError.invalidUTF8
                }
                decoded.unicodeScalars.append(scalar)
                index += length
            }

            return decoded
        }

        mutating func recordDuplicateKey(path: [PathComponent], key: String) {
            hasDuplicateKeys = true
            guard duplicateKeyPaths.count < maximumDuplicateKeyPaths else {
                duplicateKeyPathsTruncated = true
                return
            }
            guard let rendered = makePath(path, appending: .key(key),
                                           maximumBytes: maximumDuplicateKeyPathBytes) else {
                duplicateKeyPathsTruncated = true
                return
            }
            duplicateKeyPaths.append(rendered)
        }

        func makePath(_ components: [PathComponent],
                      appending finalComponent: PathComponent,
                      maximumBytes: Int) -> String? {
            guard maximumBytes >= 1 else { return nil }
            var result = "$"
            var byteCount = 1

            func append(_ piece: String, to result: inout String,
                        byteCount: inout Int, limit: Int) -> Bool {
                let pieceBytes = piece.utf8.count
                guard pieceBytes <= limit - byteCount else { return false }
                result.append(contentsOf: piece)
                byteCount += pieceBytes
                return true
            }

            for component in components + [finalComponent] {
                switch component {
                case .index(let index):
                    guard append("[\(index)]", to: &result,
                                 byteCount: &byteCount, limit: maximumBytes) else { return nil }
                case .key(let key):
                    guard append("[\"", to: &result,
                                 byteCount: &byteCount, limit: maximumBytes) else { return nil }
                    for scalar in key.unicodeScalars {
                        let piece: String
                        switch scalar.value {
                        case 0x22: piece = "\\\""
                        case 0x5C: piece = "\\\\"
                        case 0x00...0x1F:
                            let hex = String(scalar.value, radix: 16, uppercase: true)
                            piece = "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                        default: piece = String(scalar)
                        }
                        guard append(piece, to: &result,
                                     byteCount: &byteCount, limit: maximumBytes) else { return nil }
                    }
                    guard append("\"]", to: &result,
                                 byteCount: &byteCount, limit: maximumBytes) else { return nil }
                }
            }
            return result
        }

        func parseHexCodeUnit(at start: Int) throws -> UInt16 {
            guard start >= 0, start + 3 < bytes.count else {
                throw StrictJSONError.unexpectedEnd
            }
            var value: UInt16 = 0
            for index in start...(start + 3) {
                let byte = bytes[index]
                let digit: UInt16
                switch byte {
                case 0x30...0x39: digit = UInt16(byte - 0x30)
                case 0x41...0x46: digit = UInt16(byte - 0x41 + 10)
                case 0x61...0x66: digit = UInt16(byte - 0x61 + 10)
                default: throw StrictJSONError.invalidString(index)
                }
                value = (value << 4) | digit
            }
            return value
        }

        mutating func parseNumber() throws -> String {
            let start = offset
            _ = consumeIf(0x2D)
            try checkNumberLength(from: start)

            if consumeIf(0x30) {
                try checkNumberLength(from: start)
                if offset < bytes.count, isDigit(bytes[offset]) { throw StrictJSONError.invalidNumber(offset) }
            } else {
                guard try consumeDigits(firstMustBeNonZero: true, tokenStart: start) else {
                    throw StrictJSONError.invalidNumber(offset)
                }
            }

            if consumeIf(0x2E) {
                try checkNumberLength(from: start)
                guard try consumeDigits(firstMustBeNonZero: false, tokenStart: start) else {
                    throw StrictJSONError.invalidNumber(offset)
                }
            }
            if offset < bytes.count, bytes[offset] == 0x65 || bytes[offset] == 0x45 {
                offset += 1
                try checkNumberLength(from: start)
                if offset < bytes.count, bytes[offset] == 0x2B || bytes[offset] == 0x2D {
                    offset += 1
                    try checkNumberLength(from: start)
                }
                guard try consumeDigits(firstMustBeNonZero: false, tokenStart: start) else {
                    throw StrictJSONError.invalidNumber(offset)
                }
            }
            try checkNumberLength(from: start)
            return String(decoding: bytes[start..<offset], as: UTF8.self)
        }

        mutating func checkNumberLength(from start: Int) throws {
            guard offset - start <= maximumNumberTokenBytes else {
                throw StrictJSONError.numberLimitExceeded
            }
        }

        mutating func consumeDigits(firstMustBeNonZero: Bool, tokenStart: Int) throws -> Bool {
            let start = offset
            if firstMustBeNonZero {
                guard offset < bytes.count, (0x31...0x39).contains(bytes[offset]) else { return false }
                offset += 1
                try checkNumberLength(from: tokenStart)
            }
            while offset < bytes.count, isDigit(bytes[offset]) {
                offset += 1
                try checkNumberLength(from: tokenStart)
            }
            return offset > start
        }

        mutating func consumeLiteral(_ literal: String) throws {
            let expected = Array(literal.utf8)
            guard offset + expected.count <= bytes.count,
                  Array(bytes[offset..<(offset + expected.count)]) == expected else {
                throw StrictJSONError.unexpectedToken(offset)
            }
            offset += expected.count
        }

        mutating func consumeNode() throws {
            guard nodeCount < maximumNodeCount else {
                throw StrictJSONError.nodeLimitExceeded
            }
            nodeCount += 1
        }

        mutating func consumeIf(_ byte: UInt8) -> Bool {
            guard offset < bytes.count, bytes[offset] == byte else { return false }
            offset += 1
            return true
        }

        func isDigit(_ byte: UInt8) -> Bool { (0x30...0x39).contains(byte) }
        func isHex(_ byte: UInt8) -> Bool {
            (0x30...0x39).contains(byte) || (0x41...0x46).contains(byte) || (0x61...0x66).contains(byte)
        }
    }
}
