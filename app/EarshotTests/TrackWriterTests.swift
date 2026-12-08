import AVFoundation
import XCTest
@testable import earshot

final class TrackWriterTests: XCTestCase {
    func testNoGapWhenFramesMatchHostTime() {
        XCTAssertEqual(TrackWriter.gapFrames(written: 48000, hostSecondsSinceFirst: 1.0, sampleRate: 48000), 0)
    }

    func testJitterUnderToleranceIsIgnored() {
        XCTAssertEqual(TrackWriter.gapFrames(written: 48000, hostSecondsSinceFirst: 1.2, sampleRate: 48000), 0)
    }

    func testStallIsFilledWithItsRealLength() {
        // 10 s written, next buffer stamped 55 s after the first: a 45 s stall, as in the 2026-12-08 call.
        XCTAssertEqual(TrackWriter.gapFrames(written: 480_000, hostSecondsSinceFirst: 55, sampleRate: 48000),
                       45 * 48000)
    }

    func testWriterAheadOfClockInsertsNothing() {
        XCTAssertEqual(TrackWriter.gapFrames(written: 96000, hostSecondsSinceFirst: 1.0, sampleRate: 48000), 0)
    }

    func testFileKeepsWallClockLengthAcrossAStall() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("gap-\(UUID()).caf")
        defer { try? FileManager.default.removeItem(at: url) }
        let w = try TrackWriter(url: url, sampleRate: 48000)
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4800)!
        buf.frameLength = 4800
        let t0 = mach_absolute_time()
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        let ticksPerSecond = 1e9 * Double(tb.denom) / Double(tb.numer)
        w.write(buf, hostTime: t0)
        w.write(buf, hostTime: t0 + UInt64(2.0 * ticksPerSecond))   // a 1.9 s stall after 0.1 s
        w.close()
        XCTAssertEqual(w.frames, 2 * 48000 + 4800)
        XCTAssertEqual(w.gapSeconds, 1.9, accuracy: 0.01)
    }
}
