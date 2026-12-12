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
        XCTAssertEqual(document.duplicateKeyPaths, ["$[\"outer\"][\"same\"]", "$[\"top\"]"])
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
    }

    func testStringTokenLimitRejectsOversizedStrings() throws {
        let parser = StrictJSONParser(maximumStringTokenBytes: 4)
        XCTAssertNoThrow(try parser.parse(Data(#"\"ab\""#.utf8)))
        XCTAssertThrowsError(try parser.parse(Data(#"\"abc\""#.utf8)))
        XCTAssertThrowsError(try parser.parse(Data(#"{\"abc\":true}"#.utf8)))
    }

    func testNodeLimitCountsValuesAndObjectKeys() throws {
        let parser = StrictJSONParser(maximumNodeCount: 2)
        XCTAssertNoThrow(try parser.parse(Data("[true]".utf8)))
        XCTAssertThrowsError(try parser.parse(Data("[true,false]".utf8)))
        XCTAssertThrowsError(try parser.parse(Data(#"{\"a\":true}"#.utf8)))
    }

    func testUnicodeCanonicalEquivalentKeysRemainDistinct() throws {
        let document = try StrictJSONParser().parse(Data("{\"é\":true,\"é\":false}".utf8))
        XCTAssertTrue(document.duplicateKeyPaths.isEmpty)
    }
}
