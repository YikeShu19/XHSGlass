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
    /// 重复键所在路径；包含嵌套对象中的重复键。
    public let duplicateKeyPaths: [String]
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

    public init(maximumInputBytes: Int = 8 * 1024 * 1024,
                maximumNestingDepth: Int = 128,
                maximumStringTokenBytes: Int = 1024 * 1024,
                maximumNodeCount: Int = 100_000) {
        self.maximumInputBytes = maximumInputBytes
        self.maximumNestingDepth = maximumNestingDepth
        self.maximumStringTokenBytes = maximumStringTokenBytes
        self.maximumNodeCount = maximumNodeCount
    }

    public func parse(_ data: Data) throws -> StrictJSONDocument {
        guard maximumInputBytes >= 0, maximumNestingDepth >= 0,
              maximumStringTokenBytes >= 0, maximumNodeCount >= 0 else {
            throw StrictJSONError.invalidParserLimits
        }
        guard data.count <= maximumInputBytes else { throw StrictJSONError.inputTooLarge }

        var scanner = Scanner(bytes: Array(data),
                               maximumNestingDepth: maximumNestingDepth,
                               maximumStringTokenBytes: maximumStringTokenBytes,
                               maximumNodeCount: maximumNodeCount)
        let root = try scanner.parseValue(path: "$", depth: 0)
        scanner.skipWhitespace()
        guard scanner.isAtEnd else { throw StrictJSONError.trailingBytes(scanner.offset) }
        return StrictJSONDocument(root: root, duplicateKeyPaths: scanner.duplicateKeyPaths)
    }

    private struct Scanner {
        let bytes: [UInt8]
        let maximumNestingDepth: Int
        let maximumStringTokenBytes: Int
        let maximumNodeCount: Int
        var offset = 0
        var nodeCount = 0
        var duplicateKeyPaths: [String] = []

        var isAtEnd: Bool { offset >= bytes.count }

        mutating func skipWhitespace() {
            while offset < bytes.count {
                switch bytes[offset] {
                case 0x20, 0x09, 0x0A, 0x0D: offset += 1
                default: return
                }
            }
        }

        mutating func parseValue(path: String, depth: Int) throws -> StrictJSONValue {
            guard depth <= maximumNestingDepth else { throw StrictJSONError.nestingLimitExceeded }
            skipWhitespace()
            guard offset < bytes.count else { throw StrictJSONError.unexpectedEnd }
            try consumeNode()

            switch bytes[offset] {
            case 0x7B:
                guard depth < maximumNestingDepth else { throw StrictJSONError.nestingLimitExceeded }
                return try parseObject(path: path, depth: depth + 1)
            case 0x5B:
                guard depth < maximumNestingDepth else { throw StrictJSONError.nestingLimitExceeded }
                return try parseArray(path: path, depth: depth + 1)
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

        mutating func parseObject(path: String, depth: Int) throws -> StrictJSONValue {
            offset += 1
            skipWhitespace()
            var pairs: [(String, StrictJSONValue)] = []
            var seen = Set<Data>()

            if consumeIf(0x7D) { return .object(pairs) }

            while true {
                skipWhitespace()
                guard offset < bytes.count, bytes[offset] == 0x22 else {
                    throw StrictJSONError.unexpectedToken(offset)
                }
                try consumeNode()
                let key = try parseString()
                let childPath = path + "[\"" + escapePathKey(key) + "\"]"
                if !seen.insert(Data(key.utf8)).inserted {
                    duplicateKeyPaths.append(childPath)
                }

                skipWhitespace()
                guard consumeIf(0x3A) else { throw StrictJSONError.unexpectedToken(offset) }
                let value = try parseValue(path: childPath, depth: depth)
                pairs.append((key, value))

                skipWhitespace()
                if consumeIf(0x7D) { break }
                guard consumeIf(0x2C) else { throw StrictJSONError.unexpectedToken(offset) }
            }
            return .object(pairs)
        }

        mutating func parseArray(path: String, depth: Int) throws -> StrictJSONValue {
            offset += 1
            skipWhitespace()
            var values: [StrictJSONValue] = []
            if consumeIf(0x5D) { return .array(values) }

            while true {
                let childPath = path + "[\(values.count)]"
                values.append(try parseValue(path: childPath, depth: depth))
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
                    let token = Data(bytes[start..<offset])
                    // JSON文本中的原始非转义字节必须是合法UTF-8；转义序列另行按UTF-16代理项规则检查。
                    guard String(data: token, encoding: .utf8) != nil else {
                        throw StrictJSONError.invalidUTF8
                    }
                    guard let decoded = try? JSONSerialization.jsonObject(with: token, options: [.fragmentsAllowed]) as? String else {
                        throw StrictJSONError.invalidString(start)
                    }
                    return decoded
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

        func escapePathKey(_ key: String) -> String {
            var escaped = ""
            for scalar in key.unicodeScalars {
                switch scalar.value {
                case 0x22: escaped += "\\\""
                case 0x5C: escaped += "\\\\"
                case 0x00...0x1F:
                    let hex = String(scalar.value, radix: 16, uppercase: true)
                    escaped += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                default:
                    escaped += String(scalar)
                }
            }
            return escaped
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

            if consumeIf(0x30) {
                if offset < bytes.count, isDigit(bytes[offset]) { throw StrictJSONError.invalidNumber(offset) }
            } else {
                guard consumeDigits(firstMustBeNonZero: true) else { throw StrictJSONError.invalidNumber(offset) }
            }

            if consumeIf(0x2E) {
                guard consumeDigits(firstMustBeNonZero: false) else { throw StrictJSONError.invalidNumber(offset) }
            }
            if offset < bytes.count, bytes[offset] == 0x65 || bytes[offset] == 0x45 {
                offset += 1
                if offset < bytes.count, bytes[offset] == 0x2B || bytes[offset] == 0x2D { offset += 1 }
                guard consumeDigits(firstMustBeNonZero: false) else { throw StrictJSONError.invalidNumber(offset) }
            }
            return String(decoding: bytes[start..<offset], as: UTF8.self)
        }

        mutating func consumeDigits(firstMustBeNonZero: Bool) -> Bool {
            let start = offset
            if firstMustBeNonZero {
                guard offset < bytes.count, (0x31...0x39).contains(bytes[offset]) else { return false }
                offset += 1
            }
            while offset < bytes.count, isDigit(bytes[offset]) { offset += 1 }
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
