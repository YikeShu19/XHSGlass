import XCTest
@testable import XHSGlassCore

final class OfflineCoreTests: XCTestCase {
    func testBaselineHasExpected34KeysAndSplit() {
        XCTAssertEqual(ConfigurationBaseline.items.count, 34)
        XCTAssertEqual(ConfigurationBaseline.enabledCount, 32)
        XCTAssertEqual(ConfigurationBaseline.disabledCount, 2)
        XCTAssertEqual(Set(ConfigurationBaseline.items.map(\.key)).count, 34)
    }

    func testStrictBooleanDoesNotAcceptNumbersOrStrings() throws {
        let data = Data(#"{"a":true,"b":false,"c":1,"d":0,"e":"true"}"#.utf8)
        let document = try StrictJSONParser().parse(data)
        guard let pairs = document.root.objectPairs else {
            return XCTFail("顶层应为对象")
        }
        let values = Dictionary(pairs, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(values["a"]?.strictBoolean, true)
        XCTAssertEqual(values["b"]?.strictBoolean, false)
        XCTAssertNil(values["c"]?.strictBoolean)
        XCTAssertNil(values["d"]?.strictBoolean)
        XCTAssertNil(values["e"]?.strictBoolean)
    }

    func testDuplicateKeysAreReportedIncludingNestedObjects() throws {
        let data = Data(#"{"outer":{"same":true,"same":false},"top":1,"top":2}"#.utf8)
        let document = try StrictJSONParser().parse(data)
        XCTAssertTrue(document.hasDuplicateKeys)
        XCTAssertFalse(document.duplicateKeyPathsTruncated)
        XCTAssertEqual(document.duplicateKeyPaths, ["$[\"outer\"][\"same\"]", "$[\"top\"]"])
    }

    func testDuplicateDetectionAfterSmallObjectKeySetPromotion() throws {
        let data = Data(#"{"k0":0,"k1":1,"k2":2,"k3":3,"k4":4,"k5":5,"k6":6,"k7":7,"later":1,"later":2}"#.utf8)
        let document = try StrictJSONParser().parse(data)
        XCTAssertTrue(document.hasDuplicateKeys)
        XCTAssertEqual(document.duplicateKeyPaths, ["$[\"later\"]"])
        XCTAssertFalse(document.duplicateKeyPathsTruncated)
    }

    func testDuplicateKeyAtSmallObjectThreshold() throws {
        let data = Data(#"{"k0":0,"k1":1,"k2":2,"k3":3,"k4":4,"k5":5,"k6":6,"k7":7,"k0":8}"#.utf8)
        let document = try StrictJSONParser().parse(data)

        XCTAssertTrue(document.hasDuplicateKeys)
        XCTAssertEqual(document.duplicateKeyPaths, ["$[\"k0\"]"])
        XCTAssertFalse(document.duplicateKeyPathsTruncated)
    }

    func testDuplicateOldKeyAfterSmallObjectKeySetPromotion() throws {
        let data = Data(#"{"k0":0,"k1":1,"k2":2,"k3":3,"k4":4,"k5":5,"k6":6,"k7":7,"promote":8,"k0":9}"#.utf8)
        let document = try StrictJSONParser().parse(data)

        XCTAssertTrue(document.hasDuplicateKeys)
        XCTAssertEqual(document.duplicateKeyPaths, ["$[\"k0\"]"])
        XCTAssertFalse(document.duplicateKeyPathsTruncated)
    }

    func testDuplicateKeyAppearingThreeTimes() throws {
        let data = Data(#"{"flag":1,"flag":2,"flag":3}"#.utf8)
        let document = try StrictJSONParser().parse(data)

        XCTAssertTrue(document.hasDuplicateKeys)
        XCTAssertEqual(document.duplicateKeyPaths, [
            "$[\"flag\"]",
            "$[\"flag\"]"
        ])
        XCTAssertFalse(document.duplicateKeyPathsTruncated)
    }

    func testFiveStatusesAndUnknownKeys() throws {
        let data = Data(#"{"ios_liquid_glass_enable":true,"ios_applet_liquid_glass_adapter":false,"ios_base_vc_liquid_glass_adapter_enable":"true","extra_flag":true}"#.utf8)
        let document = try StrictJSONParser().parse(data)
        let smallBaseline = Array(ConfigurationBaseline.items.prefix(4))
        let result = ConfigurationAuditor.audit(document, baseline: smallBaseline)

        XCTAssertEqual(result.findings[0].status, .matchesExpected)
        XCTAssertEqual(result.findings[1].status, .oppositeToExpected)
        XCTAssertEqual(result.findings[2].status, .typeAnomaly)
        XCTAssertEqual(result.findings[3].status, .missing)
        XCTAssertEqual(result.unknownKeys, ["extra_flag"])
    }

    func testDuplicateKeyMakesAllFindingsUndetermined() throws {
        let data = Data(#"{"ios_liquid_glass_enable":true,"ios_liquid_glass_enable":false}"#.utf8)
        let result = ConfigurationAuditor.audit(try StrictJSONParser().parse(data))
        XCTAssertTrue(result.findings.allSatisfy { $0.status == .undetermined })
        XCTAssertFalse(DiagnosticReport(audit: result).isConclusive)
    }

    func testDuplicateUnknownKeyMakesAuditUndetermined() throws {
        let data = Data(#"{"extra_flag":true,"extra_flag":false}"#.utf8)
        let document = try StrictJSONParser().parse(data)
        let result = ConfigurationAuditor.audit(document)

        XCTAssertTrue(document.hasDuplicateKeys)
        XCTAssertEqual(document.duplicateKeyPaths, ["$[\"extra_flag\"]"])
        XCTAssertTrue(result.findings.allSatisfy { $0.status == .undetermined })
        XCTAssertTrue(result.unknownKeys.isEmpty)
        XCTAssertNotNil(result.globalError)
        XCTAssertFalse(DiagnosticReport(audit: result).isConclusive)
    }

    func testNestedDuplicateKeyMakesEntireAuditUndetermined() throws {
        let data = Data(#"{"ios_liquid_glass_enable":true,"extra":{"flag":1,"flag":2}}"#.utf8)
        let document = try StrictJSONParser().parse(data)
        let result = ConfigurationAuditor.audit(document)

        XCTAssertTrue(document.hasDuplicateKeys)
        XCTAssertEqual(document.duplicateKeyPaths, ["$[\"extra\"][\"flag\"]"])
        XCTAssertTrue(result.findings.allSatisfy { $0.status == .undetermined })
        XCTAssertNotNil(result.globalError)
        XCTAssertFalse(DiagnosticReport(audit: result).isConclusive)
    }

    func testNestedDuplicateInsideNonObjectRootRemainsUndetermined() throws {
        let data = Data(#"[{"flag":1,"flag":2}]"#.utf8)
        let document = try StrictJSONParser().parse(data)
        let result = ConfigurationAuditor.audit(document)

        XCTAssertTrue(document.hasDuplicateKeys)
        XCTAssertEqual(document.duplicateKeyPaths, ["$[0][\"flag\"]"])
        XCTAssertTrue(result.findings.allSatisfy { $0.status == .undetermined })
        XCTAssertNotNil(result.globalError)
        XCTAssertFalse(DiagnosticReport(audit: result).isConclusive)
    }

    func testNonObjectRootIsUndetermined() throws {
        let document = try StrictJSONParser().parse(Data("[true,false]".utf8))
        let result = ConfigurationAuditor.audit(document)
        XCTAssertTrue(result.findings.allSatisfy { $0.status == .undetermined })
    }

    func testMalformedJSONIsRejected() {
        XCTAssertThrowsError(try StrictJSONParser().parse(Data(#"{"flag":tru}"#.utf8)))
        XCTAssertThrowsError(try StrictJSONParser().parse(Data(#"{"number":01}"#.utf8)))
        XCTAssertThrowsError(try StrictJSONParser().parse(Data(#"{"trailing":true,}"#.utf8)))
    }

    func testInputByteLimitAllowsExactBoundaryAndRejectsOneByteOver() throws {
        let parser = StrictJSONParser(maximumInputBytes: 4)

        XCTAssertNoThrow(try parser.parse(Data("null".utf8)))

        XCTAssertThrowsError(try parser.parse(Data("null ".utf8))) { error in
            XCTAssertEqual(error as? StrictJSONError, .inputTooLarge)
        }
    }

    func testRootContainerRespectsZeroNestingLimit() {
        let parser = StrictJSONParser(maximumNestingDepth: 0)
        XCTAssertThrowsError(try parser.parse(Data("{}".utf8)))
        XCTAssertThrowsError(try parser.parse(Data("[]".utf8)))
        XCTAssertNoThrow(try parser.parse(Data("true".utf8)))
    }

    func testNestedContainerRespectsNestingLimit() {
        let parser = StrictJSONParser(maximumNestingDepth: 1)
        XCTAssertNoThrow(try parser.parse(Data(#"{"a":true}"#.utf8)))
        XCTAssertThrowsError(try parser.parse(Data(#"{"a":{}}"#.utf8)))
    }

    func testEscapedAndLiteralEquivalentKeysAreDuplicates() throws {
        let document = try StrictJSONParser().parse(Data(#"{"a":true,"\u0061":false}"#.utf8))
        XCTAssertEqual(document.duplicateKeyPaths.count, 1)
    }

    func testNegativeParserLimitsAreRejected() {
        XCTAssertThrowsError(try StrictJSONParser(maximumInputBytes: -1).parse(Data("null".utf8)))
        XCTAssertThrowsError(try StrictJSONParser(maximumNestingDepth: -1).parse(Data("null".utf8)))
        XCTAssertThrowsError(try StrictJSONParser(maximumStringTokenBytes: -1).parse(Data("null".utf8)))
        XCTAssertThrowsError(try StrictJSONParser(maximumNodeCount: -1).parse(Data("null".utf8)))
        XCTAssertThrowsError(try StrictJSONParser(maximumNumberTokenBytes: -1).parse(Data("null".utf8)))
        XCTAssertThrowsError(try StrictJSONParser(maximumDuplicateKeyPaths: -1).parse(Data("null".utf8)))
        XCTAssertThrowsError(try StrictJSONParser(maximumDuplicateKeyPathBytes: -1).parse(Data("null".utf8)))
    }

    func testStringTokenLimitRejectsOversizedStrings() throws {
        let parser = StrictJSONParser(maximumStringTokenBytes: 4)
        XCTAssertNoThrow(try parser.parse(Data("\"ab\"".utf8)))
        XCTAssertThrowsError(try parser.parse(Data("\"abc\"".utf8)))
        XCTAssertThrowsError(try parser.parse(Data("{\"abc\":true}".utf8)))
    }

    func testNodeLimitCountsValuesAndObjectKeys() throws {
        let parser = StrictJSONParser(maximumNodeCount: 2)
        XCTAssertNoThrow(try parser.parse(Data("[true]".utf8)))
        XCTAssertThrowsError(try parser.parse(Data("[true,false]".utf8)))
        XCTAssertThrowsError(try parser.parse(Data("{\"a\":true}".utf8)))
    }

    func testUnicodeCanonicalEquivalentKeysRemainDistinct() throws {
        let document = try StrictJSONParser().parse(Data("{\"é\":true,\"é\":false}".utf8))
        XCTAssertTrue(document.duplicateKeyPaths.isEmpty)
    }

    func testUnicodeSurrogatePairsAreValidated() throws {
        let parser = StrictJSONParser()
        XCTAssertNoThrow(try parser.parse(Data(#""\uD83D\uDE00""#.utf8)))
        XCTAssertThrowsError(try parser.parse(Data(#""\uD83D""#.utf8)))
        XCTAssertThrowsError(try parser.parse(Data(#""\uDE00""#.utf8)))
        XCTAssertThrowsError(try parser.parse(Data(#""\uD83D\u0041""#.utf8)))
        XCTAssertThrowsError(try parser.parse(Data(#""\uD83D\uD83D\uDE00""#.utf8)))
    }

    func testDuplicateKeyPathEscapesControlCharacters() throws {
        let data = Data(#"{"line\nbreak":true,"line\nbreak":false}"#.utf8)
        let document = try StrictJSONParser().parse(data)
        XCTAssertEqual(document.duplicateKeyPaths, ["$[\"line\\u000Abreak\"]"])
    }

    func testInvalidRawUTF8InsideStringIsRejected() {
        let invalidUTF8 = Data([0x22, 0xC3, 0x28, 0x22])
        XCTAssertThrowsError(try StrictJSONParser().parse(invalidUTF8)) { error in
            XCTAssertEqual(error as? StrictJSONError, .invalidUTF8)
        }
    }

    func testStringDecoderPreservesEscapesAndUnicode() throws {
        let escaped = Data(#""\"\\\/\b\f\n\r\t""#.utf8)
        let escapedDocument = try StrictJSONParser().parse(escaped)
        guard case let .string(escapedValue) = escapedDocument.root else {
            return XCTFail("字符串令牌应解码为字符串")
        }
        XCTAssertEqual(escapedValue, "\"\\/\u{8}\u{C}\n\r\t")

        let unicodeDocument = try StrictJSONParser().parse(Data(#""\u4E2D\uD83D\uDE00""#.utf8))
        guard case let .string(unicodeValue) = unicodeDocument.root else {
            return XCTFail("Unicode转义应解码为字符串")
        }
        XCTAssertEqual(unicodeValue, "中😀")

        let rawUnicodeDocument = try StrictJSONParser().parse(Data("\"中文😀\"".utf8))
        guard case let .string(rawUnicodeValue) = rawUnicodeDocument.root else {
            return XCTFail("原始UTF-8应解码为字符串")
        }
        XCTAssertEqual(rawUnicodeValue, "中文😀")
    }

    func testStringDecoderRejectsInvalidUTF8ScalarSequences() {
        let invalidSequences: [Data] = [
            Data([0x22, 0xC0, 0xAF, 0x22]),
            Data([0x22, 0xED, 0xA0, 0x80, 0x22]),
            Data([0x22, 0xF4, 0x90, 0x80, 0x80, 0x22]),
            Data([0x22, 0xE2, 0x82, 0x22])
        ]
        for data in invalidSequences {
            XCTAssertThrowsError(try StrictJSONParser().parse(data))
        }
    }

    func testStringLimitCountsQuotesAndEscapedBytes() throws {
        let exactLimit = StrictJSONParser(maximumStringTokenBytes: 4)
        XCTAssertNoThrow(try exactLimit.parse(Data(#""ab""#.utf8)))
        XCTAssertThrowsError(try exactLimit.parse(Data(#""\u0061""#.utf8)))
    }

    func testEmptyAndDuplicateBaselinesAreNotConclusive() throws {
        let document = try StrictJSONParser().parse(Data("{}".utf8))
        let empty = ConfigurationAuditor.audit(document, baseline: [])
        XCTAssertNotNil(empty.globalError)
        XCTAssertFalse(DiagnosticReport(audit: empty).isConclusive)

        let repeated = [
            ConfigurationBaseline.Item(key: "same", expectedValue: true),
            ConfigurationBaseline.Item(key: "same", expectedValue: false)
        ]
        let duplicate = ConfigurationAuditor.audit(document, baseline: repeated)
        XCTAssertTrue(duplicate.findings.allSatisfy { $0.status == .undetermined })
        XCTAssertFalse(DiagnosticReport(audit: duplicate).isConclusive)
    }

    func testEmptyDiagnosticReportIsNotConclusive() {
        let emptyResult = ConfigurationAuditResult(
            findings: [],
            unknownKeys: [],
            duplicateKeyPaths: [],
            globalError: nil
        )
        XCTAssertFalse(DiagnosticReport(audit: emptyResult).isConclusive)
    }

    func testDuplicateDetectionSurvivesPathCountLimit() throws {
        let parser = StrictJSONParser(maximumDuplicateKeyPaths: 1)
        let document = try parser.parse(Data(#"{"a":1,"a":2,"b":3,"b":4}"#.utf8))
        XCTAssertTrue(document.hasDuplicateKeys)
        XCTAssertEqual(document.duplicateKeyPaths.count, 1)
        XCTAssertTrue(document.duplicateKeyPathsTruncated)
        let audit = ConfigurationAuditor.audit(document)
        XCTAssertTrue(audit.findings.allSatisfy { $0.status == .undetermined })
        XCTAssertNotNil(audit.globalError)
    }

    func testDuplicateDetectionSurvivesPathLengthLimit() throws {
        let parser = StrictJSONParser(maximumDuplicateKeyPathBytes: 8)
        let document = try parser.parse(Data(#"{"long-key":1,"long-key":2}"#.utf8))
        XCTAssertTrue(document.hasDuplicateKeys)
        XCTAssertTrue(document.duplicateKeyPaths.isEmpty)
        XCTAssertTrue(document.duplicateKeyPathsTruncated)
        let audit = ConfigurationAuditor.audit(document)
        XCTAssertNotNil(audit.globalError)
        XCTAssertTrue(audit.findings.allSatisfy { $0.status == .undetermined })
    }

    func testNumberTokenLengthLimit() throws {
        let parser = StrictJSONParser(maximumNumberTokenBytes: 4)
        XCTAssertNoThrow(try parser.parse(Data("1234".utf8)))
        XCTAssertThrowsError(try parser.parse(Data("12345".utf8))) { error in
            XCTAssertEqual(error as? StrictJSONError, .numberLimitExceeded)
        }
        XCTAssertThrowsError(try parser.parse(Data("-1.2e3".utf8))) { error in
            XCTAssertEqual(error as? StrictJSONError, .numberLimitExceeded)
        }
    }

    func testDuplicateKeyPathCountLimitCanBeZero() throws {
        let parser = StrictJSONParser(maximumDuplicateKeyPaths: 0)
        let document = try parser.parse(Data(#"{"flag":1,"flag":2}"#.utf8))

        XCTAssertTrue(document.hasDuplicateKeys)
        XCTAssertTrue(document.duplicateKeyPaths.isEmpty)
        XCTAssertTrue(document.duplicateKeyPathsTruncated)

        let audit = ConfigurationAuditor.audit(document)
        XCTAssertNotNil(audit.globalError)
        XCTAssertTrue(audit.findings.allSatisfy { $0.status == .undetermined })
        XCTAssertFalse(DiagnosticReport(audit: audit).isConclusive)
    }

    func testDuplicateKeyPathLengthLimitsOfZeroAndOne() throws {
        for limit in [0, 1] {
            let parser = StrictJSONParser(maximumDuplicateKeyPathBytes: limit)
            let document = try parser.parse(Data(#"{"a":1,"a":2}"#.utf8))

            XCTAssertTrue(document.hasDuplicateKeys)
            XCTAssertTrue(document.duplicateKeyPaths.isEmpty)
            XCTAssertTrue(document.duplicateKeyPathsTruncated)
            XCTAssertTrue(document.duplicateKeyPaths.allSatisfy { $0.utf8.count <= limit })

            let audit = ConfigurationAuditor.audit(document)
            XCTAssertNotNil(audit.globalError)
            XCTAssertTrue(audit.findings.allSatisfy { $0.status == .undetermined })
            XCTAssertFalse(DiagnosticReport(audit: audit).isConclusive)
        }
    }

    func testDuplicateKeyPathCountAndLengthLimitsAreAppliedTogether() throws {
        let parser = StrictJSONParser(maximumDuplicateKeyPaths: 2,
                                      maximumDuplicateKeyPathBytes: 6)
        let data = Data(#"{"a":1,"a":2,"long-key":3,"long-key":4,"b":5,"b":6,"c":7,"c":8}"#.utf8)
        let document = try parser.parse(data)

        XCTAssertTrue(document.hasDuplicateKeys)
        XCTAssertEqual(document.duplicateKeyPaths, ["$[\"a\"]", "$[\"b\"]"])
        XCTAssertTrue(document.duplicateKeyPathsTruncated)
        XCTAssertTrue(document.duplicateKeyPaths.allSatisfy { $0.utf8.count <= 6 })

        let audit = ConfigurationAuditor.audit(document)
        XCTAssertNotNil(audit.globalError)
        XCTAssertTrue(audit.findings.allSatisfy { $0.status == .undetermined })
        XCTAssertFalse(DiagnosticReport(audit: audit).isConclusive)
    }

    func testDuplicatePathLengthIsBoundedForDeepNesting() throws {
        let parser = StrictJSONParser(maximumNestingDepth: 8,
                                      maximumDuplicateKeyPathBytes: 24)
        let document = try parser.parse(Data(#"{"a":{"b":{"c":{"d":{"same":1,"same":2}}}}}"#.utf8))
        XCTAssertTrue(document.hasDuplicateKeys)
        XCTAssertTrue(document.duplicateKeyPathsTruncated)
        XCTAssertTrue(document.duplicateKeyPaths.allSatisfy { $0.utf8.count <= 24 })
    }

}
