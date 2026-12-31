import XCTest
@testable import UpTo

final class PlanLimitsTests: XCTestCase {
    private func date(_ text: String) -> Date { Date(timeIntervalSince1970: TimeInterval(Timestamp.seconds(text)!)) }

    func testClaudeCode() throws {
        func report(_ usage: String) -> LimitReport? {
            PlanLimits.claudeCode(state: Data(#"{"numStartups":3,"cachedUsageUtilization":\#(usage)}"#.utf8))
        }
        let full = try XCTUnwrap(report("""
            {"fetchedAtMs":1798624800123,"utilization":{
                "five_hour":{"utilization":91,"utilization_precise":90.5,"resets_at":"2026-12-30T12:00:00.123456+00:00"},
                "seven_day":{"utilization":26,"resets_at":"2027-01-05T10:00:00+00:00"},"seven_day_opus":null,
                "limits":[{"kind":"weekly_all","percent":26,"resets_at":null,"scope":null},
                          {"kind":"weekly_scoped","percent":0,"resets_at":null,"scope":{"model":{"display_name":"Fable"}}}]}}
            """))
        XCTAssertEqual(full.agent, .claudeCode)
        XCTAssertEqual(full.timestamp, 1_798_624_800)
        XCTAssertEqual(full.limits, [
            UsageLimit(used: 0.905, minutes: 300, resetsAt: date("2026-12-30T12:00:00Z")),
            UsageLimit(used: 0.26, minutes: 10_080, resetsAt: date("2027-01-05T10:00:00Z")),
            UsageLimit(used: 0, minutes: 10_080, resetsAt: nil, scope: "Fable"),
        ])

        // A plan without a five-hour limit, and one the app knows nothing about.
        XCTAssertEqual(report(#"{"fetchedAtMs":1,"utilization":{"five_hour":null,"seven_day":{"utilization":5}}}"#)?.limits.map(\.name), ["Weekly limit"])
        XCTAssertNil(report("null"))
        XCTAssertNil(report(#"{"renamed":true}"#))
        XCTAssertNil(PlanLimits.claudeCode(state: Data("{".utf8)))
    }

    func testAntigravity() throws {
        let answer = """
            {"command":{"name":"usage","data":{"groups":[
                {"name":"Gemini Models","buckets":[
                    {"id":"a","window":"weekly","remaining_fraction":0.75,"reset_time":"2027-01-05T10:00:00Z"},
                    {"id":"b","window":"5h","remaining_fraction":1},{"id":"c","window":"5h"},{"id":"d","window":"new","remaining_fraction":1}]},
                {"name":"Claude and GPT models","buckets":[{"id":"e","window":"weekly","remaining_fraction":1}]}]}}}
            """
        let report = try XCTUnwrap(PlanLimits.antigravity(answer: Data(answer.utf8), at: Date(timeIntervalSince1970: 5)))
        XCTAssertEqual(report.timestamp, 5)
        XCTAssertEqual(report.limits, [
            UsageLimit(used: 0, minutes: 300, resetsAt: nil, scope: "Gemini"),
            UsageLimit(used: 0.25, minutes: 10_080, resetsAt: date("2027-01-05T10:00:00Z"), scope: "Gemini"),
            UsageLimit(used: 0, minutes: 10_080, resetsAt: nil, scope: "Claude and GPT"),
        ])
        XCTAssertEqual(report.limits[1].name, "Weekly limit · Gemini")
        XCTAssertNil(PlanLimits.antigravity(answer: Data("Error: sign in first".utf8), at: Date()))
    }

    func testOnlyLimitsInUseAreShownNextToTheMainOnes() {
        func shown(_ limits: [UsageLimit]) -> [UsageLimit] {
            AgentUsage(agent: .antigravity, days: [], hours: [], sessionsLastActive: [], limits: limits).shownLimits
        }
        let main = UsageLimit(used: 0, minutes: 300, resetsAt: nil, scope: "Gemini")
        let idle = UsageLimit(used: 0, minutes: 300, resetsAt: nil, scope: "Claude and GPT")
        let used = UsageLimit(used: 0.1, minutes: 10_080, resetsAt: nil, scope: "Claude and GPT")
        XCTAssertEqual(shown([main, idle, used]), [main, used])
        XCTAssertEqual(shown([]), [])
    }
}

final class AgentCommandTests: XCTestCase {
    private func install(_ script: String, in home: String) throws -> AgentCommand {
        let tool = home + "/.local/bin/tool"
        for folder in [home + "/.local/bin", AgentCommand.folder(home: home)] {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        }
        try Data("#!/bin/sh\n\(script)\n".utf8).write(to: URL(fileURLWithPath: tool))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool)
        return AgentCommand(home: home)
    }

    func testOutput() async throws {
        let home = try TemporaryFolder()
        let command = try install(#"echo "$1 $EXTRA $(basename "$PWD")"; cat; echo noise >&2"#, in: home.path)
        let output = await command.output(of: "tool", ["a b"], adding: ["EXTRA": "x"])
        XCTAssertEqual(output, Data("a b x cache\n".utf8))
        let missing = await command.output(of: "no-such-tool", [])
        XCTAssertNil(missing)
    }

    func testFailureAndTimeout() async throws {
        let home = try TemporaryFolder()
        let failed = await (try install("echo half; exit 1", in: home.path)).output(of: "tool", [])
        XCTAssertNil(failed)
        let start = Date()
        let slow = await (try install("exec sleep 20", in: home.path)).output(of: "tool", [], timeout: 0.2)
        XCTAssertNil(slow)
        XCTAssertLessThan(-start.timeIntervalSinceNow, 10)
    }
}
