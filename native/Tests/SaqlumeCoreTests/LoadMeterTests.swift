import Foundation
import Testing
@testable import SaqlumeCore

/// The cores of every process, look by look (task 606).
@Suite struct LoadMeterTests {
    private let start = Date(timeIntervalSince1970: 1_000)
    private let shell = process(10, at: 900)
    private let build = process(11, at: 950)

    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    private static func process(_ pid: Int32, at second: UInt64) -> ProcessIdentity {
        ProcessIdentity(pid: pid, startTime: second * 1_000_000, uid: 501)
    }

    private func times(_ own: TimeInterval, reaped: TimeInterval = 0) -> RunTimes { RunTimes(own: own, reaped: reaped) }

    @Test func theFirstLookHasNoCores() {
        var meter = LoadMeter()
        #expect(meter.look(at: start, times: [shell: times(40)], parents: [:], running: [shell]) == nil)
        let second = meter.look(at: at(5), times: [shell: times(50)], parents: [:], running: [shell])
        #expect(second == [shell: 2])
    }

    @Test func aChildShorterThanACycleIsItsParents() {
        var meter = LoadMeter()
        _ = meter.look(at: start, times: [shell: times(1)], parents: [:], running: [shell])
        let cores = meter.look(at: at(5), times: [shell: times(1, reaped: 20)], parents: [:], running: [shell])
        #expect(cores == [shell: 4])
    }

    @Test func aNewProcessCountsWholeAndAnOlderOneFromNow() {
        var meter = LoadMeter()
        _ = meter.look(at: start, times: [:], parents: [:], running: [])
        let new = Self.process(12, at: 1_002)
        let cores = meter.look(at: at(5), times: [new: times(10), build: times(300)], parents: [:], running: [new, build])
        #expect(cores == [new: 2, build: 0])
    }

    @Test func whatAChildWasSeenWithIsNotCountedAgainWhenItIsReaped() {
        var meter = LoadMeter()
        let parents = [build: shell]
        _ = meter.look(at: start, times: [shell: times(1), build: times(100)], parents: parents, running: [shell, build])
        // It ran five more seconds and ended; the shell reaped all of it.
        let cores = meter.look(at: at(5), times: [shell: times(1, reaped: 105)], parents: [:], running: [shell])
        #expect(cores == [shell: 1])
    }

    @Test func aChildReapedTwoLooksLaterIsNoBurst() {
        var meter = LoadMeter()
        _ = meter.look(at: start, times: [shell: times(1), build: times(100)], parents: [build: shell], running: [shell, build])
        #expect(meter.look(at: at(5), times: [shell: times(1)], parents: [:], running: [shell]) == [shell: 0])
        let cores = meter.look(at: at(10), times: [shell: times(1, reaped: 100)], parents: [:], running: [shell])
        #expect(cores == [shell: 0])
    }

    @Test func theDebtOfAParentThatNeverWaitsIsLetGo() {
        var meter = LoadMeter()
        _ = meter.look(at: start, times: [shell: times(1), build: times(100)], parents: [build: shell], running: [shell, build])
        for cycle in 1...LoadMeter.patience {
            _ = meter.look(at: at(Double(cycle) * 5), times: [shell: times(1)], parents: [:], running: [shell])
        }
        let after = Double(LoadMeter.patience + 1) * 5
        let cores = meter.look(at: at(after), times: [shell: times(1, reaped: 10)], parents: [:], running: [shell])
        #expect(cores == [shell: 2])
    }

    @Test func theTimeOfABranchGoesToTheAncestorStillRunning() {
        var meter = LoadMeter()
        let leaf = Self.process(12, at: 960)
        _ = meter.look(
            at: start, times: [shell: times(1), build: times(10), leaf: times(30)],
            parents: [build: shell, leaf: build], running: [shell, build, leaf])
        let cores = meter.look(at: at(5), times: [shell: times(1, reaped: 45)], parents: [:], running: [shell])
        #expect(cores == [shell: 1])
    }

    @Test func aPidUsedAgainIsAnotherProcess() {
        var meter = LoadMeter()
        _ = meter.look(at: start, times: [build: times(100)], parents: [:], running: [build])
        let other = Self.process(11, at: 1_003)
        #expect(meter.look(at: at(5), times: [other: times(5)], parents: [:], running: [other]) == [other: 1])
    }

    @Test func sleepIsNotTimeTheMachineWorked() {
        var meter = LoadMeter()
        _ = meter.look(at: start, times: [shell: times(0)], parents: [:], running: [shell])
        let cores = meter.look(at: at(605), times: [shell: times(10)], parents: [:], running: [shell], slept: 600)
        #expect(cores == [shell: 2])
    }

    @Test func aProcessNotReadOnceIsCountedFromWhatItHad() {
        var meter = LoadMeter()
        _ = meter.look(at: start, times: [shell: times(10)], parents: [:], running: [shell])
        #expect(meter.look(at: at(5), times: [:], parents: [:], running: [shell]) == [:])
        #expect(meter.look(at: at(10), times: [shell: times(15)], parents: [:], running: [shell]) == [shell: 1])
    }

    /// The memory comes with the times, off this very process.
    @Test func theMemoryOfAProcessIsRead() throws {
        let me = try #require(try SystemServices.libprocSystem().processMetadata(pid: getpid())).identity
        let reader = SystemServices.runTimes()
        let before = try #require(reader.times(of: me)).privateBytes
        let size = 64 << 20
        let block = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16_384)
        for offset in stride(from: 0, to: size, by: 4_096) { block.storeBytes(of: UInt8.random(in: 1...255), toByteOffset: offset, as: UInt8.self) }
        let after = try #require(reader.times(of: me)).privateBytes
        block.deallocate()
        #expect(before > 0)
        #expect(after > before + UInt64(size) / 2)
    }
}
