import Foundation

/// 纯数据报告模型，不负责写文件、联网或读取设备。
public struct DiagnosticReport: Sendable {
    public let generatedAt: Date
    public let audit: ConfigurationAuditResult

    public init(generatedAt: Date = Date(), audit: ConfigurationAuditResult) {
        self.generatedAt = generatedAt
        self.audit = audit
    }

    public var totalCount: Int { audit.findings.count }

    public func count(for status: ConfigurationStatus) -> Int {
        audit.findings.filter { $0.status == status }.count
    }

    public var isConclusive: Bool {
        totalCount > 0 &&
        audit.globalError == nil &&
        audit.findings.allSatisfy { $0.status != .undetermined }
    }
}
