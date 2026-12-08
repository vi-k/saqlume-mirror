import Foundation
import XCTest
@testable import SaqlumeCore

final class RuntimeSupervisorTests: XCTestCase {
    func testTenThousandFastSamplesStayBoundedAndKeepTheLatest() async throws {
        let supervisor = RuntimeSupervisor(
            capacities: RuntimeQueueCapacities(persistence: 32, rules: 24)
        )

        for index in 0..<10_000 {
            let host = try makeHostSample(index)
            await supervisor.accept(
                sample: host,
                ruleInput: RuleInput(
                    host: host,
                    swapGrowthBytesInLastFiveMinutes: nil,
                    newProcessCountInLastTwoMinutes: nil,
                    agents: []
                )
            )
        }

        let dropped = await supervisor.droppedUnderPressure()
        let persistence = await supervisor.drainPersistence()
        let rules = await supervisor.drainRules()
        XCTAssertEqual(dropped, (10_000 - 32) + (10_000 - 24))
        XCTAssertEqual(persistence.count, 32)
        XCTAssertEqual(persistence.last?.cpuPercent.percent, 9_999)
        XCTAssertEqual(rules.count, 24)
        XCTAssertEqual(rules.last?.host.cpuPercent.percent, 9_999)
    }

    func testStoppedSupervisorAcceptsNothingMore() async throws {
        let supervisor = RuntimeSupervisor()
        await supervisor.stopAccepting()

        await supervisor.accept(sample: try makeHostSample(1), ruleInput: nil)

        let persistence = await supervisor.drainPersistence()
        XCTAssertTrue(persistence.isEmpty)
    }

    func testRulesQueuePreservesAgentEvidenceIndependentlyFromPersistence() async throws {
        let supervisor = RuntimeSupervisor(
            capacities: RuntimeQueueCapacities(persistence: 1, rules: 2)
        )
        let host = try makeHostSample(7)
        let agent = AgentRuleInput(
            targetIdentity: "session-7",
            cpuCores: CoreEquivalents(cores: 4.2),
            identicalDescendantCount: 11,
            observedAt: host.capturedAt,
            hookProgress: HookProgressEvidence(
                lastProgressAt: host.capturedAt,
                observedAt: host.capturedAt
            )
        )

        await supervisor.accept(
            sample: host,
            ruleInput: RuleInput(
                host: host,
                swapGrowthBytesInLastFiveMinutes: 3_221_225_472,
                newProcessCountInLastTwoMinutes: 21,
                agents: [agent]
            )
        )

        let rules = await supervisor.drainRules()
        let persistence = await supervisor.drainPersistence()
        let queued = try XCTUnwrap(rules.first)
        XCTAssertEqual(rules.count, 1)
        XCTAssertEqual(queued.host.capturedAt, host.capturedAt)
        XCTAssertEqual(queued.host.cpuPercent.percent, 7)
        XCTAssertEqual(queued.swapGrowthBytesInLastFiveMinutes, 3_221_225_472)
        XCTAssertEqual(queued.newProcessCountInLastTwoMinutes, 21)
        XCTAssertEqual(queued.agents?.map(\.targetIdentity), ["session-7"])
        XCTAssertEqual(queued.agents?.first?.cpuCores.cores, 4.2)
        XCTAssertEqual(queued.agents?.first?.identicalDescendantCount, 11)
        XCTAssertEqual(persistence, [host])
    }

    func testRulesQueueStaysEmptyWhenTheCycleHasNoRuleInput() async throws {
        let supervisor = RuntimeSupervisor()
        let host = try makeHostSample(3)

        await supervisor.accept(sample: host, ruleInput: nil)

        let rules = await supervisor.drainRules()
        let persistence = await supervisor.drainPersistence()
        XCTAssertEqual(rules.count, 0)
        XCTAssertEqual(persistence, [host])
    }

    func testTerminationSignalResumesAllWaitersOnceWithoutUsingLiveSignals() async {
        let termination = RuntimeTerminationSignal()
        let first = Task { await termination.wait() }
        let second = Task { await termination.wait() }
        await Task.yield()

        await termination.requestShutdown()
        await termination.requestShutdown()
        await first.value
        await second.value

        let requested = await termination.wasRequested()
        XCTAssertTrue(requested)
        await termination.wait()
    }

    private func makeHostSample(_ index: Int) throws -> HostSample {
        try HostSample(
            capturedAt: Date(timeIntervalSince1970: TimeInterval(index)),
            cpuPercent: MachineCPUShare(percent: Double(index)),
            memoryUsedBytes: 1,
            memoryTotalBytes: 2,
            userProcessCount: index
        )
    }

}
