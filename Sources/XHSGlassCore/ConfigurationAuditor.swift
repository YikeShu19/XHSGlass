import Foundation

public enum ConfigurationStatus: String, Sendable, CaseIterable {
    case matchesExpected = "符合预期"
    case oppositeToExpected = "与预期相反"
    case missing = "缺失"
    case typeAnomaly = "类型异常"
    case undetermined = "无法判断"
}

public struct ConfigurationFinding: Sendable {
    public let key: String
    public let expectedValue: Bool
    public let actualBoolean: Bool?
    public let actualType: String
    public let status: ConfigurationStatus
}

public struct ConfigurationAuditResult: Sendable {
    public let findings: [ConfigurationFinding]
    public let unknownKeys: [String]
    public let duplicateKeyPaths: [String]
    public let globalError: String?

    public var counts: [ConfigurationStatus: Int] {
        Dictionary(uniqueKeysWithValues: ConfigurationStatus.allCases.map { status in
            (status, findings.filter { $0.status == status }.count)
        })
    }
}

public enum ConfigurationAuditor {
    public static func audit(_ document: StrictJSONDocument,
                             baseline: [ConfigurationBaseline.Item] = ConfigurationBaseline.items) -> ConfigurationAuditResult {
        let baselineKeyBytes = baseline.map { Data($0.key.utf8) }
        let uniqueBaselineKeys = Set(baselineKeyBytes)
        guard !baseline.isEmpty,
              baseline.allSatisfy({ !$0.key.isEmpty }),
              uniqueBaselineKeys.count == baseline.count else {
            let reason = baseline.isEmpty
                ? "配置基准为空，无法进行有效检查。"
                : "配置基准包含空键或重复键，无法进行可靠判断。"
            return ConfigurationAuditResult(
                findings: baseline.map {
                    ConfigurationFinding(key: $0.key, expectedValue: $0.expectedValue,
                                          actualBoolean: nil, actualType: "基准定义无效",
                                          status: .undetermined)
                },
                unknownKeys: [],
                duplicateKeyPaths: document.duplicateKeyPaths,
                globalError: reason
            )
        }

        guard !document.hasDuplicateKeys else {
            return ConfigurationAuditResult(
                findings: baseline.map {
                    ConfigurationFinding(key: $0.key, expectedValue: $0.expectedValue,
                                          actualBoolean: nil, actualType: "重复键导致无法安全判定",
                                          status: .undetermined)
                },
                unknownKeys: [],
                duplicateKeyPaths: document.duplicateKeyPaths,
                globalError: document.duplicateKeyPathsTruncated
                    ? "检测到重复键；部分诊断路径因资源上限未保存，整份快照不参与逐键判断。"
                    : "检测到重复键，整份快照不参与逐键判断。"
            )
        }

        guard let pairs = document.root.objectPairs else {
            return ConfigurationAuditResult(
                findings: baseline.map {
                    ConfigurationFinding(key: $0.key, expectedValue: $0.expectedValue,
                                          actualBoolean: nil, actualType: "顶层不是对象",
                                          status: .undetermined)
                },
                unknownKeys: [],
                duplicateKeyPaths: [],
                globalError: "JSON顶层结构不是对象。"
            )
        }

        let knownKeyBytes = Set(baseline.map { Data($0.key.utf8) })
        let unknown = pairs.map(\.0).filter { !knownKeyBytes.contains(Data($0.utf8)) }

        let findings = baseline.map { item -> ConfigurationFinding in
            let expectedKey = Data(item.key.utf8)
            guard let value = pairs.first(where: { Data($0.0.utf8) == expectedKey })?.1 else {
                return ConfigurationFinding(key: item.key, expectedValue: item.expectedValue,
                                             actualBoolean: nil, actualType: "不存在",
                                             status: .missing)
            }
            guard let actual = value.strictBoolean else {
                return ConfigurationFinding(key: item.key, expectedValue: item.expectedValue,
                                             actualBoolean: nil, actualType: Self.typeName(value),
                                             status: .typeAnomaly)
            }
            return ConfigurationFinding(key: item.key, expectedValue: item.expectedValue,
                                         actualBoolean: actual, actualType: "布尔值",
                                         status: actual == item.expectedValue ? .matchesExpected : .oppositeToExpected)
        }

        return ConfigurationAuditResult(findings: findings, unknownKeys: unknown,
                                        duplicateKeyPaths: [], globalError: nil)
    }

    private static func typeName(_ value: StrictJSONValue) -> String {
        switch value {
        case .object: return "对象"
        case .array: return "数组"
        case .string: return "字符串"
        case .number: return "数字"
        case .boolean: return "布尔值"
        case .null: return "null"
        }
    }
}
