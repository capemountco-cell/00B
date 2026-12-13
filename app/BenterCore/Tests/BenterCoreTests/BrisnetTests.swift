import XCTest
@testable import BenterCore

final class BrisnetTests: XCTestCase {
    /// One row in the single-file layout; `set` uses Brisnet's one-based field numbers.
    static func row(_ set: [Int: String]) -> String {
        var f = Array(repeating: "", count: 1435)
        for (k, v) in set { f[k - 1] = v }
        return f.joined(separator: ",")
    }

    func horse(race: Int, post: Int, name: String, extra: [Int: String] = [:]) -> String {
        Self.horse(race: race, post: post, name: name, extra: extra)
    }

    static func horse(race: Int, post: Int, name: String, extra: [Int: String] = [:]) -> String {
        var set: [Int: String] = [
            1: "\"AQU\"", 2: "20261213", 3: "\(race)", 4: "\(post)", 6: "1320", 7: "\"D\"", 12: "50000",
            28: "\"SMITH, JOHN\"", 33: "\"ORTIZ I JR\"", 43: "\"\(post)\"", 44: "4.50", 45: "\"\(name)\"", 51: "122",
            97: "10", 98: "3", 224: "30",
            1147: "100", 1148: "20", 1152: "100", 1153: "10", 1157: "8", 1158: "4", 35: "20", 36: "5",
            256: "20261113", 257: "20261001", 258: "20260901", 259: "20260801",
            316: "1320", 317: "1760", 318: "-1430", 319: "1320",
            346: "8", 347: "10", 348: "1", 349: "6",
            556: "40000", 616: "1", 617: "10", 618: "1", 619: "",
            846: "90", 847: "", 848: "80", 849: "70",
        ]
        for (k, v) in extra { set[k] = v }
        return row(set)
    }

    func testReadsRacesRunnersAndInputs() throws {
        let text = [
            horse(race: 2, post: 2, name: "Late, Not \"\"Never\"\""),
            horse(race: 1, post: 1, name: "First Timer", extra: [256: "", 257: "", 258: "", 259: "", 97: "0", 98: "0", 224: "", 44: ""]),
            horse(race: 2, post: 1, name: "Early Bird", extra: [6: "1870", 7: "\"T\""]),
            "garbage,line",
        ].joined(separator: "\r\n")
        let card = try BrisnetFile.parse(text)
        XCTAssertEqual(card.races.map(\.raceNumber), [1, 2])
        let r2 = card.races[1]
        XCTAssertEqual(r2.track, "AQU")
        XCTAssertEqual(r2.runners.map(\.name), ["Early Bird", "Late, Not \"Never\""])
        XCTAssertEqual(r2.distance, "6 furlongs")
        XCTAssertEqual(r2.surface, "Dirt")
        XCTAssertEqual(Calendar.current.component(.day, from: r2.date), 13)
        let h = r2.runners[1]
        XCTAssertEqual(h.number, 2)
        XCTAssertEqual(h.morningLine, 4.5)
        XCTAssertEqual(h.jockey, "ORTIZ I JR")
        XCTAssertEqual(h.trainer, "SMITH, JOHN")
        XCTAssertEqual(h.value(.speedLast), 90)
        XCTAssertEqual(h.value(.speedAvg)!, 80, accuracy: 1e-9)
        XCTAssertEqual(h.value(.daysOff), 30)
        XCTAssertEqual(h.value(.trainerWin)!, 15, accuracy: 1e-9)
        XCTAssertEqual(h.value(.jockeyWin)!, 25, accuracy: 1e-9, "too few starts this year, so the meet record is used")
        XCTAssertEqual(h.value(.careerWin)!, 30, accuracy: 1e-9)
        XCTAssertEqual(h.value(.classMove), 1)
        XCTAssertEqual(h.value(.post), 2)
        XCTAssertEqual(h.value(.weight), 122)
        // Runs: the win in a field of 8 and the last-of-10; one-horse and unplaced lines are skipped.
        let runs = card.runs[h.name]!
        XCTAssertEqual(runs.count, 2)
        XCTAssertEqual(runs[0].performance, 0.5)
        XCTAssertEqual(runs[0].meters, 1320 * 0.9144, accuracy: 1e-6)
        XCTAssertEqual(runs[1].performance, -0.5)
        let first = card.races[0].runners[0]
        XCTAssertNil(first.value(.speedLast))
        XCTAssertNil(first.value(.careerWin))
        XCTAssertNil(first.morningLine)
        XCTAssertNil(card.runs[first.name])
        XCTAssertThrowsError(try BrisnetFile.parse("a,b,c\n1,2,3"))
    }

    func testDistanceWordingRoundTrips() {
        for (yards, label) in [(1320.0, "6 furlongs"), (1430, "6.5 furlongs"), (1760, "1 mile"), (1870, "1 1/16 miles"),
                               (1980, "1 1/8 miles"), (2200, "1 1/4 miles"), (1830, "1 mile 70 yards"), (-1100, "5 furlongs"),
                               (1000, "1000 yards")] {
            XCTAssertEqual(BrisnetFile.distanceLabel(yards), label)
            XCTAssertEqual(Distance.meters(from: label)!, abs(yards) * 0.9144, accuracy: 0.5, label)
        }
    }

    func testImportMergesAndDoesNotRepeat() throws {
        let text = [horse(race: 1, post: 1, name: "Alpha"), horse(race: 1, post: 2, name: "Bravo", extra: [846: "70"]),
                    horse(race: 2, post: 1, name: "Charlie"), horse(race: 2, post: 2, name: "Delta")].joined(separator: "\n")
        let card = try BrisnetFile.parse(text)
        var s = AppState()
        // Race 1 is already in the app from a screenshot, with live odds and no inputs.
        var shot = Race(track: "aqu", raceNumber: 1, date: card.races[0].date,
                        runners: [Runner(number: 1, name: "ALPHA", odds: 2), Runner(number: 2, name: "Bravo", odds: 3)])
        shot.distance = ""
        s.upsert(shot)
        let first = s.importCard(card)
        XCTAssertEqual(first, AppState.ImportSummary(added: 1, updated: 1, horses: 4))
        XCTAssertEqual(s.races.count, 2)
        let merged = s.race(shot.id)!
        XCTAssertEqual(merged.runners.count, 2)
        XCTAssertEqual(merged.runners[0].odds, 2)
        XCTAssertEqual(merged.runners[0].value(.speedLast), 90)
        XCTAssertEqual(merged.runners[0].morningLine, 4.5)
        XCTAssertEqual(merged.distance, "6 furlongs")
        XCTAssertEqual(s.profile(for: "alpha")?.runs.count, 2)
        // The inputs now separate the two horses.
        let q = s.quotes(for: merged)
        XCTAssertGreaterThan(q[0].fundamentalProb, q[1].fundamentalProb)
        let again = s.importCard(card)
        XCTAssertEqual(again, AppState.ImportSummary(added: 0, updated: 2, horses: 0))
        XCTAssertEqual(s.races.count, 2)
        XCTAssertEqual(s.profile(for: "alpha")?.runs.count, 2)
    }
}
