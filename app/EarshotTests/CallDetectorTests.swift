import XCTest
@testable import earshot

final class CallDetectorTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    let own: pid_t = 999

    func proc(_ bundle: String, input: Bool, pid: pid_t = 100) -> AudioProcess {
        AudioProcess(objectID: 1, pid: pid, bundleID: bundle, isRunningInput: input, isRunningOutput: true)
    }

    func run(_ steps: [(TimeInterval, [AudioProcess])], from start: CallDetector.State = .init())
        -> (CallDetector.State, [CallDetector.Event]) {
        var state = start
        var all: [CallDetector.Event] = []
        for (t, snap) in steps {
            let (next, events) = CallDetector.evaluate(snapshot: snap, state: state, now: t0 + t, ownPid: own)
            state = next
            all += events
        }
        return (state, all)
    }

    func testHelperProcessMatchesByPrefix() {
        let (_, events) = run([(0, [proc("company.thebrowser.browser.helper", input: true),
                                    proc("com.apple.Music", input: true, pid: 5)])])
        XCTAssertEqual(events, [.callStarted("company.thebrowser.Browser")])
        XCTAssertEqual(CallDetector.appName(for: "company.thebrowser.Browser"), "Arc")
    }

    func testOwnPidIgnored() {
        let (_, events) = run([(0, [proc("us.zoom.xos", input: true, pid: own)])])
        XCTAssertEqual(events, [])
    }

    func testEndedAfter60sWithoutInput() {
        let zoomOn = [proc("us.zoom.xos", input: true)], zoomOff = [proc("us.zoom.xos", input: false)]
        let (state, events) = run([(0, zoomOn), (10, zoomOn), (40, zoomOff), (69, zoomOff), (71, zoomOff)])
        XCTAssertEqual(events, [.callStarted("us.zoom.xos"), .callEnded("us.zoom.xos")])
        XCTAssertTrue(state.sessions.isEmpty)
    }

    func testShortMicGapDoesNotEnd() {
        let on = [proc("us.zoom.xos", input: true)]
        let (_, events) = run([(0, on), (2, []), (22, []), (24, on), (80, on)])
        XCTAssertEqual(events, [.callStarted("us.zoom.xos")])
    }

    func testDismissMutesUntilRelease() {
        let on = [proc("us.zoom.xos", input: true)]
        var (state, events) = run([(0, on)])
        XCTAssertEqual(events, [.callStarted("us.zoom.xos")])
        state.dismiss("us.zoom.xos")
        // Still in the call, after a short gap: no second prompt.
        (state, events) = run([(2, on), (4, []), (20, on)], from: state)
        XCTAssertEqual(events, [])
        // The call ends (60 s without input), a new call prompts again.
        (state, events) = run([(90, []), (100, on)], from: state)
        XCTAssertEqual(events, [.callEnded("us.zoom.xos"), .callStarted("us.zoom.xos")])
    }
}
