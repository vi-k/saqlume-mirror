import Foundation
import XCTest
@testable import SaqlumeCore

/// The thinned history the overview chart is drawn from.
///
/// A day of five-second samples is seventeen thousand rows, and the socket
/// answers one window with at most two thousand of them. These tests hold the
/// shape that lets a day arrive in one answer without pretending the gaps in it
/// were quiet minutes.
final class HostSeriesTests: XCTestCase {
    func testJointLidDisplayHistoryNeverInventsAClosedAwakeCombination() async throws {
        let store = try await openStore()
        defer { close(store) }
        let base = Date(timeIntervalSince1970: 1_777_000_200)
        for (index, states) in [[1, 2], [0, 1], [2, 3], [0, 2]].enumerated() {
            let samples = try states.enumerated().map { offset, state in
                let sample = try HostSample(
                    capturedAt: base.addingTimeInterval(Double(index * 300 + offset * 5)),
                    cpuPercent: MachineCPUShare(percent: 10),
                    memoryUsedBytes: 1000, memoryTotalBytes: 8000
                )
                var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(sample)) as? [String: Any])
                json["lidDisplayState"] = state
                return try JSONDecoder().decode(HostSample.self, from: JSONSerialization.data(withJSONObject: json))
            }
            for sample in samples { try await store.insert(host: sample) }
            let memory = HostSeriesBuilder.buckets(from: samples, bucketSeconds: 300)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(memory[0])) as? [String: Any])
            XCTAssertEqual(json["lidDisplayState"] as? Int, states.max())
        }
        let sql = try await store.hostSeries(from: base, to: base.addingTimeInterval(1200), bucketSeconds: 300)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(sql)) as? [[String: Any]])
        XCTAssertEqual(json.compactMap { $0["lidDisplayState"] as? Int }, [2, 1, 3, 2])
    }

    func testItGroupsSamplesIntoBucketsAlignedToTheClockNotToTheQuery() async throws {
        let store = try await openStore()
        defer { close(store) }
        // 1_777_000_000 is not a multiple of 300, so a bucket aligned to the
        // request would start here and one aligned to the epoch would not.
        let base = Date(timeIntervalSince1970: 1_777_000_060)
        for (offset, cpu) in [(0.0, 10.0), (5.0, 30.0), (10.0, 20.0)] {
            try await store.insert(host: try HostSample(
                capturedAt: base.addingTimeInterval(offset),
                cpuPercent: MachineCPUShare(percent: cpu),
                memoryUsedBytes: 1_000,
                memoryTotalBytes: 8_000,
                swapDeltaBytes: 7
            ))
        }

        let buckets = try await store.hostSeries(
            from: base.addingTimeInterval(-3_600),
            to: base.addingTimeInterval(3_600),
            bucketSeconds: 300
        )

        XCTAssertEqual(buckets.count, 1)
        let bucket = try XCTUnwrap(buckets.first)
        XCTAssertEqual(bucket.start.timeIntervalSince1970, 1_777_000_800 - 900)
        XCTAssertEqual(
            bucket.start.timeIntervalSince1970.truncatingRemainder(dividingBy: 300),
            0,
            "a bucket that starts where the query started drifts under the chart"
        )
        XCTAssertEqual(bucket.sampleCount, 3)
        XCTAssertEqual(bucket.cpuPercentAverage.percent, 20, accuracy: 0.000_1)
        XCTAssertEqual(bucket.cpuPercentPeak.percent, 30, accuracy: 0.000_1)
        XCTAssertEqual(bucket.swapDeltaBytes, 21)
    }

    /// The colour of the memory chart. The worst of the stretch, because a
    /// minute of critical pressure inside five calm ones is the minute worth
    /// seeing — and «worst» is by the kernel's ladder, not by the alphabet
    /// SQLite would sort the words in, where `critical` comes before `normal`.
    /// Both stores fold it the same way, or the chart would change colour when
    /// the database went into bounded memory.
    func testABucketCarriesTheWorstPressureOfItsStretch() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_060)
        let levels: [MemoryPressureLevel] = [.normal, .critical, .warning, .normal]
        let samples: [HostSample] = try levels.enumerated().map { offset, level in
            try HostSample(
                capturedAt: base.addingTimeInterval(Double(offset) * 5),
                cpuPercent: MachineCPUShare(percent: 10),
                memoryUsedBytes: 1_000,
                memoryTotalBytes: 8_000,
                memoryPressure: level,
                swapDeltaBytes: 0
            )
        }

        let store = try await openStore()
        defer { close(store) }
        for sample in samples { try await store.insert(host: sample) }
        let fromSQL = try await store.hostSeries(
            from: base.addingTimeInterval(-3_600),
            to: base.addingTimeInterval(3_600),
            bucketSeconds: 300
        )
        let inMemory = HostSeriesBuilder.buckets(from: samples, bucketSeconds: 300)

        XCTAssertEqual(fromSQL.count, 1)
        XCTAssertEqual(fromSQL.first?.memoryPressure, .critical)
        XCTAssertEqual(inMemory.count, 1)
        XCTAssertEqual(inMemory.first?.memoryPressure, .critical)
    }

    /// A stretch the helper has no reading for says so rather than saying calm:
    /// the chart draws «unknown» calm, and that is the chart's choice to make.
    func testAStretchWithNoReadingSaysUnknown() {
        let base = Date(timeIntervalSince1970: 1_777_000_060)
        let sample = try! HostSample(
            capturedAt: base,
            cpuPercent: MachineCPUShare(percent: 10),
            memoryUsedBytes: 1_000,
            memoryTotalBytes: 8_000,
            swapDeltaBytes: 0
        )

        let buckets = HostSeriesBuilder.buckets(from: [sample], bucketSeconds: 300)

        XCTAssertEqual(buckets.first?.memoryPressure, .unknown)
    }

    /// The same fold as memory pressure, for the other stepped state the machine
    /// reports: the worst of the stretch, by the ladder the levels stand on and
    /// not by the alphabet, where `critical` comes before `nominal` and `fair`
    /// before `serious`. Both stores fold it alike, or the row would change
    /// under the chart when the database fell back to bounded memory.
    func testABucketCarriesTheWorstThermalOfItsStretch() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_060)
        let levels: [ThermalLevel] = [.nominal, .serious, .fair, .nominal]
        let samples: [HostSample] = try levels.enumerated().map { offset, level in
            try HostSample(
                capturedAt: base.addingTimeInterval(Double(offset) * 5),
                cpuPercent: MachineCPUShare(percent: 10),
                memoryUsedBytes: 1_000,
                memoryTotalBytes: 8_000,
                swapDeltaBytes: 0,
                thermalState: level
            )
        }

        let store = try await openStore()
        defer { close(store) }
        for sample in samples { try await store.insert(host: sample) }
        let fromSQL = try await store.hostSeries(
            from: base.addingTimeInterval(-3_600),
            to: base.addingTimeInterval(3_600),
            bucketSeconds: 300
        )
        let inMemory = HostSeriesBuilder.buckets(from: samples, bucketSeconds: 300)

        XCTAssertEqual(fromSQL.count, 1)
        XCTAssertEqual(fromSQL.first?.thermalState, .serious)
        XCTAssertEqual(inMemory.count, 1)
        XCTAssertEqual(inMemory.first?.thermalState, .serious)
    }

    /// A Linux machine without thermal zones has no reading (task 109): a
    /// stretch of nothing but that stays no reading in both stores, and any
    /// reading in the stretch outranks it.
    func testAStretchWithoutAThermalReadingSaysSo() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_060)
        let levels: [ThermalLevel] = [.unknown, .unknown, .unknown, .unknown, .fair, .unknown]
        let samples: [HostSample] = try levels.enumerated().map { offset, level in
            try HostSample(
                // 160 s into a bucket: two, three and one sample to a bucket.
                capturedAt: base.addingTimeInterval(Double(offset) * 100),
                cpuPercent: MachineCPUShare(percent: 10),
                memoryUsedBytes: 1_000,
                memoryTotalBytes: 8_000,
                swapDeltaBytes: 0,
                thermalState: level
            )
        }

        let store = try await openStore()
        defer { close(store) }
        for sample in samples { try await store.insert(host: sample) }
        let fromSQL = try await store.hostSeries(
            from: base.addingTimeInterval(-3_600),
            to: base.addingTimeInterval(3_600),
            bucketSeconds: 300
        )
        let inMemory = HostSeriesBuilder.buckets(from: samples, bucketSeconds: 300)

        XCTAssertEqual(fromSQL.map(\.thermalState), inMemory.map(\.thermalState))
        XCTAssertEqual(inMemory.map(\.thermalState), [.unknown, .fair, .unknown])
        XCTAssertEqual(try JSONEncoder().encode(ThermalLevel.unknown), Data(#""unknown""#.utf8))
    }

    /// No reading holds nothing back: sleep, the heat rule and the gate of
    /// runs take it for `nominal`.
    func testNoThermalReadingDecidesAsNominal() {
        XCTAssertEqual(ThermalLevel.unknown.severity, ThermalLevel.nominal.severity)
        XCTAssertLessThan(ThermalLevel.unknown.severityRank, ThermalLevel.nominal.severityRank)
        XCTAssertEqual(ThermalLevel.ofRank(0), .unknown)
    }

    /// The lid is not a level but a doing, and a stretch it happened anywhere in
    /// is a stretch it happened: half a bucket of holding is still holding, and
    /// an average of a flag would say nothing anyone could read off a row.
    func testABucketRemembersTheLidWasHeldAnywhereInside() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_060)
        let held = [false, true, false, false]
        let samples: [HostSample] = try held.enumerated().map { offset, lid in
            try HostSample(
                capturedAt: base.addingTimeInterval(Double(offset) * 5),
                cpuPercent: MachineCPUShare(percent: 10),
                memoryUsedBytes: 1_000,
                memoryTotalBytes: 8_000,
                swapDeltaBytes: 0,
                lidHeld: lid
            )
        }

        let store = try await openStore()
        defer { close(store) }
        for sample in samples { try await store.insert(host: sample) }
        let fromSQL = try await store.hostSeries(
            from: base.addingTimeInterval(-3_600),
            to: base.addingTimeInterval(3_600),
            bucketSeconds: 300
        )
        let inMemory = HostSeriesBuilder.buckets(from: samples, bucketSeconds: 300)

        XCTAssertEqual(fromSQL.first?.lidHeld, true)
        XCTAssertEqual(inMemory.first?.lidHeld, true)
    }

    /// The lid itself, folded the same way and through the same two paths: a
    /// bucket the lid was down in at any point is a bucket the lid was down in.
    /// Its own case rather than a line in the one above, because the two facts
    /// are stored in two columns and read by two readers, and the day one of
    /// them is wired to the other's column this is what says so.
    func testABucketRemembersTheLidWasShutAnywhereInside() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_060)
        let shut = [false, false, true, false]
        let samples: [HostSample] = try shut.enumerated().map { offset, closed in
            try HostSample(
                capturedAt: base.addingTimeInterval(Double(offset) * 5),
                cpuPercent: MachineCPUShare(percent: 10),
                memoryUsedBytes: 1_000,
                memoryTotalBytes: 8_000,
                swapDeltaBytes: 0,
                lidHeld: false,
                lidClosed: closed
            )
        }

        let store = try await openStore()
        defer { close(store) }
        for sample in samples { try await store.insert(host: sample) }
        let fromSQL = try await store.hostSeries(
            from: base.addingTimeInterval(-3_600),
            to: base.addingTimeInterval(3_600),
            bucketSeconds: 300
        )
        let inMemory = HostSeriesBuilder.buckets(from: samples, bucketSeconds: 300)

        XCTAssertEqual(fromSQL.first?.lidClosed, true)
        XCTAssertEqual(inMemory.first?.lidClosed, true)
        // And the hold is not the lid: nothing here was being held.
        XCTAssertEqual(fromSQL.first?.lidHeld, false)
        XCTAssertEqual(inMemory.first?.lidHeld, false)
    }

    func testNetworkStateUsesTheSameThreeValuedFoldInSQLiteAndMemory() async throws {
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        let cases: [([Bool?], Bool?)] = [
            ([true, true], true),
            ([true, nil], nil),
            ([false, true, nil], false),
            ([nil, nil], nil),
        ]
        var samples: [HostSample] = []
        for (bucket, item) in cases.enumerated() {
            for (offset, value) in item.0.enumerated() {
                samples.append(try HostSample(
                    capturedAt: base.addingTimeInterval(Double(bucket * 300 + offset * 5)),
                    cpuPercent: MachineCPUShare(percent: 10),
                    memoryUsedBytes: 1_000,
                    memoryTotalBytes: 8_000,
                    hasNameService: value
                ))
            }
        }

        let store = try await openStore()
        defer { close(store) }
        for sample in samples { try await store.insert(host: sample) }
        let fromSQL = try await store.hostSeries(
            from: base,
            to: base.addingTimeInterval(1_200),
            bucketSeconds: 300
        )
        let inMemory = HostSeriesBuilder.buckets(from: samples, bucketSeconds: 300)

        XCTAssertEqual(fromSQL.map(\.hasNameService), cases.map(\.1))
        XCTAssertEqual(inMemory.map(\.hasNameService), cases.map(\.1))
    }

    /// A stretch with nothing to say about either says the calm thing, which is
    /// what the rows draw as no mark at all.
    func testAStretchSaysNothingHappenedRatherThanNothingIsKnown() {
        let base = Date(timeIntervalSince1970: 1_777_000_060)
        let sample = try! HostSample(
            capturedAt: base,
            cpuPercent: MachineCPUShare(percent: 10),
            memoryUsedBytes: 1_000,
            memoryTotalBytes: 8_000,
            swapDeltaBytes: 0
        )

        let buckets = HostSeriesBuilder.buckets(from: [sample], bucketSeconds: 300)

        XCTAssertEqual(buckets.first?.thermalState, .nominal)
        XCTAssertEqual(buckets.first?.lidHeld, false)
    }

    func testAPeakSurvivesTheAverageThatWouldHaveHiddenIt() async throws {
        let store = try await openStore()
        defer { close(store) }
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        for index in 0..<60 {
            try await store.insert(host: try HostSample(
                capturedAt: base.addingTimeInterval(Double(index) * 5),
                cpuPercent: MachineCPUShare(percent: index == 30 ? 99 : 1),
                memoryUsedBytes: index == 30 ? 9_000 : 1_000,
                memoryTotalBytes: 16_000,
                memoryCompressedBytes: index == 30 ? 4_000 : 500
            ))
        }

        let buckets = try await store.hostSeries(
            from: base,
            to: base.addingTimeInterval(300),
            bucketSeconds: 300
        )

        let bucket = try XCTUnwrap(buckets.first)
        XCTAssertLessThan(bucket.cpuPercentAverage.percent, 4)
        XCTAssertEqual(bucket.cpuPercentPeak.percent, 99, accuracy: 0.000_1)
        XCTAssertEqual(bucket.memoryUsedBytesPeak, 9_000)
        XCTAssertLessThan(bucket.memoryUsedBytesAverage, 2_000)
        // Compressed memory folds the same way, by the owner's word.
        XCTAssertEqual(bucket.memoryCompressedBytesPeak, 4_000)
        XCTAssertLessThan(bucket.memoryCompressedBytesAverage, 1_000)
        XCTAssertGreaterThan(bucket.memoryCompressedBytesAverage, 500)
    }

    func testAStretchWithNoSamplesIsMissingRatherThanZero() async throws {
        let store = try await openStore()
        defer { close(store) }
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        for offset in [0.0, 1_800.0] {
            try await store.insert(host: try HostSample(
                capturedAt: base.addingTimeInterval(offset),
                cpuPercent: MachineCPUShare(percent: 50),
                memoryUsedBytes: 1_000,
                memoryTotalBytes: 8_000
            ))
        }

        let buckets = try await store.hostSeries(
            from: base,
            to: base.addingTimeInterval(3_600),
            bucketSeconds: 300
        )

        // Half an hour with the helper stopped is a gap in the chart. A bucket
        // reporting zero per cent would say the machine was idle instead.
        XCTAssertEqual(buckets.count, 2)
        XCTAssertEqual(
            buckets.last!.start.timeIntervalSince1970
                - buckets.first!.start.timeIntervalSince1970,
            1_800
        )
    }

    func testTheBoundedModeAnswersTheSameShapeFromWhatItStillHolds() async throws {
        let memory = BoundedMemoryPersistence()
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        for (offset, cpu) in [(0.0, 20.0), (5.0, 40.0)] {
            await memory.insert(host: try HostSample(
                capturedAt: base.addingTimeInterval(offset),
                cpuPercent: MachineCPUShare(percent: cpu),
                memoryUsedBytes: 2_000,
                memoryTotalBytes: 8_000
            ))
        }

        let buckets = await memory.hostSeries(
            from: base.addingTimeInterval(-300),
            to: base.addingTimeInterval(300),
            bucketSeconds: 300
        )

        let bucket = try XCTUnwrap(buckets.first)
        XCTAssertEqual(bucket.sampleCount, 2)
        XCTAssertEqual(bucket.cpuPercentAverage.percent, 30, accuracy: 0.000_1)
        XCTAssertEqual(bucket.cpuPercentPeak.percent, 40, accuracy: 0.000_1)
        XCTAssertEqual(
            bucket.start.timeIntervalSince1970.truncatingRemainder(dividingBy: 300),
            0
        )
    }

    func testTheBucketWidthComesFromTheWindowAndTheCountAsked() {
        XCTAssertEqual(
            HostSeries.bucketSeconds(window: 24 * 60 * 60, buckets: 288),
            300
        )
        XCTAssertEqual(HostSeries.bucketSeconds(window: 3_600, buckets: 60), 60)
        // A window shorter than the buckets asked for cannot go below a second,
        // and a bucket of zero seconds would divide by nothing at all.
        XCTAssertEqual(HostSeries.bucketSeconds(window: 10, buckets: 1_000), 1)
        XCTAssertEqual(HostSeries.bucketSeconds(window: 0, buckets: 288), 1)
    }

    func testIncidentsComeBackNewestFirstAndNoMoreThanAsked() async throws {
        let store = try await openStore()
        defer { close(store) }
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        for (index, offset) in [0.0, 3_600.0, 7_200.0, 10_800.0].enumerated() {
            try await store.upsert(incident: Incident(
                id: "incident-\(index)",
                ruleID: "host.process_burst",
                severity: "warning",
                status: "active",
                message: "A burst of processes.",
                openedAt: base.addingTimeInterval(offset)
            ))
        }

        let page = try await store.incidents(
            from: base.addingTimeInterval(-60),
            to: base.addingTimeInterval(86_400),
            limit: 2
        )

        // Newest first, because the page exists to show what just happened.
        XCTAssertEqual(page.map(\.id), ["incident-3", "incident-2"])
    }

    func testAnIncidentOutsideTheWindowStaysOutside() async throws {
        let store = try await openStore()
        defer { close(store) }
        let base = Date(timeIntervalSince1970: 1_777_000_000)
        try await store.upsert(incident: Incident(
            id: "old",
            ruleID: "host.disk_free",
            severity: "critical",
            status: "recovered",
            message: "Disk was low.",
            openedAt: base
        ))

        let page = try await store.incidents(
            from: base.addingTimeInterval(60),
            to: base.addingTimeInterval(3_600),
            limit: 100
        )

        XCTAssertTrue(page.isEmpty)
    }

    private func openStore() async throws -> PersistentPersistence {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("hs-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return try await PersistentPersistence.open(
            at: root.appendingPathComponent("saqlume.sqlite3")
        )
    }

    private func close(_ store: PersistentPersistence) {
        let connection = store.connection
        Task { await connection.close() }
    }
}
