import HassDesign
import Testing

struct SceneClockTests {
    @Test func wrapsAndCoalescesCrossfades() {
        var clock = SceneClock(kind: 0)
        clock.show(4)
        for _ in 0..<4 { clock.advance(0.1) }
        clock.show(5)
        #expect(clock.to == 4 && clock.fading)
        for _ in 0..<5 { clock.advance(0.1) }
        #expect(clock.to == 5 && clock.fading)
        for _ in 0..<2500 { clock.advance(0.1) }
        #expect(clock.time >= 0 && clock.time < 244)
    }

    @Test func pausedClockDoesNotAdvance() {
        var clock = SceneClock()
        clock.set(.covered, true)
        clock.advance(0.1)
        #expect(clock.time == 0)
        clock.set(.covered, false)
        clock.advance(0.1)
        #expect(clock.time > 0)
    }
}
