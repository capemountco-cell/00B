import Foundation

/// A day's card read from a Brisnet single-file past performance data file (the comma-delimited ".DRF").
public struct BrisnetCard: Equatable, Sendable {
    public var races: [Race]
    /// Each horse's earlier runs, keyed by name as printed in the file.
    public var runs: [String: [PastRun]]
}

/// Reads the Brisnet single-file format: one row per horse, about 1,435 fields, no header row.
/// Field positions below are zero-based (Brisnet's documentation counts from one).
public enum BrisnetFile {
    public enum Failure: Error, Equatable { case notABrisnetFile }

    enum F {
        static let track = 0, date = 1, raceNumber = 2, post = 3, distanceYards = 5, surface = 6, purse = 11
        static let allWeather = 24, trainer = 27, trainerMeetStarts = 28, trainerMeetWins = 29
        static let jockey = 32, jockeyMeetStarts = 34, jockeyMeetWins = 35
        static let program = 42, morningLine = 43, name = 44, weight = 50
        static let lifeStarts = 96, lifeWins = 97, daysOff = 223
        static let ppDate = 255, ppDistance = 315, ppEntrants = 345, ppPurse = 555, ppFinish = 615, ppSpeed = 845
        static let trainerYearStarts = 1146, trainerYearWins = 1147, trainerPrevStarts = 1151, trainerPrevWins = 1152
        static let jockeyYearStarts = 1156, jockeyYearWins = 1157, jockeyPrevStarts = 1161, jockeyPrevWins = 1162
        static let minimumFields = 900
    }

    /// Reads the data file, or the .zip it was downloaded in.
    public static func parse(_ data: Data) throws -> BrisnetCard {
        if Zip.isZip(data) {
            let files = try Zip.files(in: data)
            // The card is the .DRF entry; fall back to whichever entry reads as one.
            let ordered = files.filter { $0.name.lowercased().hasSuffix(".drf") } + files.filter { !$0.name.lowercased().hasSuffix(".drf") }
            for file in ordered where !Zip.isZip(file.contents) {
                if let card = try? parse(file.contents) { return card }
            }
            throw Failure.notABrisnetFile
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw Failure.notABrisnetFile
        }
        return try parse(text)
    }

    public static func parse(_ text: String) throws -> BrisnetCard {
        var byRace: [Int: Race] = [:]
        var runs: [String: [PastRun]] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            let f = fields(String(line))
            func s(_ i: Int) -> String { i < f.count ? f[i].trimmingCharacters(in: .whitespaces) : "" }
            func d(_ i: Int) -> Double? { Double(s(i)).flatMap { $0.isFinite ? $0 : nil } }
            guard f.count >= F.minimumFields, let date = day(s(F.date)), let number = Int(s(F.raceNumber)), number > 0,
                  !s(F.name).isEmpty else { continue }
            let name = s(F.name)
            let post = Int(s(F.post)) ?? 0
            let program = Int(s(F.program).prefix { $0.isNumber }) ?? post
            var runner = Runner(number: program > 0 ? program : post, name: name,
                                morningLine: d(F.morningLine).flatMap { $0 > 0 ? $0 : nil },
                                jockey: s(F.jockey), trainer: s(F.trainer))

            var speeds: [Double] = []
            var lastPurse: Double?
            var past: [PastRun] = []
            for k in 0..<10 {
                guard let when = day(s(F.ppDate + k)) else { continue }
                if let speed = d(F.ppSpeed + k), speed > 0 { speeds.append(speed) }
                if lastPurse == nil, let p = d(F.ppPurse + k), p > 0 { lastPurse = p }
                if let yards = d(F.ppDistance + k), yards != 0, let n = Int(s(F.ppEntrants + k)), n >= 2,
                   let finish = Int(s(F.ppFinish + k)), finish >= 1 {
                    past.append(PastRun(date: when, meters: abs(yards) * 0.9144,
                                        performance: PastRun.performance(position: Double(finish), fieldSize: n)))
                }
            }
            runner.set(.speedLast, speeds.first)
            if !speeds.isEmpty {
                let recent = speeds.prefix(3)
                runner.set(.speedAvg, recent.reduce(0, +) / Double(recent.count))
            }
            runner.set(.daysOff, d(F.daysOff).flatMap { $0 > 0 ? $0 : nil })
            runner.set(.jockeyWin, rate(d(F.jockeyYearStarts), d(F.jockeyYearWins), d(F.jockeyPrevStarts), d(F.jockeyPrevWins),
                                        d(F.jockeyMeetStarts), d(F.jockeyMeetWins)))
            runner.set(.trainerWin, rate(d(F.trainerYearStarts), d(F.trainerYearWins), d(F.trainerPrevStarts), d(F.trainerPrevWins),
                                         d(F.trainerMeetStarts), d(F.trainerMeetWins)))
            if let starts = d(F.lifeStarts), starts > 0 { runner.set(.careerWin, 100 * (d(F.lifeWins) ?? 0) / starts) }
            if let today = d(F.purse), today > 0, let last = lastPurse {
                runner.set(.classMove, today > last * 1.2 ? 1 : (today < last * 0.8 ? -1 : 0))
            }
            if post > 0 { runner.set(.post, Double(post)) }
            runner.set(.weight, d(F.weight).flatMap { $0 > 0 ? $0 : nil })

            var race = byRace[number] ?? Race(track: s(F.track), raceNumber: number, date: date,
                                              distance: d(F.distanceYards).map(distanceLabel) ?? "",
                                              surface: surface(s(F.surface), allWeather: s(F.allWeather)))
            race.runners.append(runner)
            byRace[number] = race
            if !past.isEmpty { runs[name] = past }
        }
        guard !byRace.isEmpty else { throw Failure.notABrisnetFile }
        var races = byRace.values.sorted { $0.raceNumber < $1.raceNumber }
        for i in races.indices { races[i].runners.sort { $0.number < $1.number } }
        return BrisnetCard(races: races, runs: runs)
    }

    /// Win percentage over this year and last; falls back to the current meet when there are few starts.
    static func rate(_ ys: Double?, _ yw: Double?, _ ps: Double?, _ pw: Double?, _ ms: Double?, _ mw: Double?) -> Double? {
        let starts = (ys ?? 0) + (ps ?? 0)
        if starts >= 10 { return 100 * ((yw ?? 0) + (pw ?? 0)) / starts }
        if let ms, ms >= 5 { return 100 * (mw ?? 0) / ms }
        return nil
    }

    /// Splits one comma-delimited row; text fields are wrapped in double quotes.
    static func fields(_ line: String) -> [String] {
        var out: [String] = [], current = "", quoted = false
        var chars = line.makeIterator()
        var pending = chars.next()
        while let c = pending {
            pending = chars.next()
            if quoted {
                if c == "\"" {
                    if pending == "\"" { current.append("\""); pending = chars.next() } else { quoted = false }
                } else { current.append(c) }
            } else if c == "\"" {
                quoted = true
            } else if c == "," {
                out.append(current); current = ""
            } else {
                current.append(c)
            }
        }
        out.append(current)
        return out
    }

    /// "20261213" as noon local time on that day.
    static func day(_ text: String) -> Date? {
        guard text.count == 8, let y = Int(text.prefix(4)), let m = Int(text.dropFirst(4).prefix(2)), let d = Int(text.suffix(2)),
              y > 1900, (1...12).contains(m), (1...31).contains(d) else { return nil }
        return Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: 12))
    }

    static func surface(_ code: String, allWeather: String) -> String {
        if allWeather.uppercased() == "A" { return "Synthetic" }
        switch code.uppercased() {
        case "T": return "Turf"
        case "D": return "Dirt"
        default: return ""
        }
    }

    /// Yards as the usual racing wording. A negative value in the file marks an "about" distance.
    static func distanceLabel(_ yards: Double) -> String {
        let y = Int(abs(yards).rounded())
        guard y > 0 else { return "" }
        if y < 1760 {
            guard y % 110 == 0 else { return "\(y) yards" }
            let f = Double(y) / 220
            return f == f.rounded() ? "\(Int(f)) furlongs" : "\(f) furlongs"
        }
        let extra = y - 1760 * (y / 1760), miles = y / 1760
        if extra == 0 { return miles == 1 ? "1 mile" : "\(miles) miles" }
        if extra % 110 == 0 {
            var n = extra / 110, den = 16
            while n % 2 == 0 { n /= 2; den /= 2 }
            return "\(miles) \(n)/\(den) miles"
        }
        return miles == 1 ? "1 mile \(extra) yards" : "\(y) yards"
    }
}

extension AppState {
    public struct ImportSummary: Equatable, Sendable {
        public var added: Int
        public var updated: Int
        public var horses: Int

        public init(added: Int = 0, updated: Int = 0, horses: Int = 0) {
            self.added = added
            self.updated = updated
            self.horses = horses
        }
    }

    /// Adds a Brisnet card. A race already in the app (same track, number and day, not yet official) keeps its
    /// odds and bets and takes the file's inputs; past runs already on record are not added twice.
    @discardableResult
    public mutating func importCard(_ card: BrisnetCard) -> ImportSummary {
        var summary = ImportSummary()
        let cal = Calendar.current
        for incoming in card.races.reversed() {
            if var existing = races.first(where: {
                !$0.isSettled && $0.raceNumber == incoming.raceNumber && $0.track.lowercased() == incoming.track.lowercased()
                    && cal.isDate($0.date, inSameDayAs: incoming.date)
            }) {
                for new in incoming.runners {
                    if let i = existing.runners.firstIndex(where: { HorseProfile.key($0.name) == HorseProfile.key(new.name) }) {
                        for f in Factor.allCases where !f.isComputed { if let v = new.value(f) { existing.runners[i].set(f, v) } }
                        if existing.runners[i].morningLine == nil { existing.runners[i].morningLine = new.morningLine }
                        if existing.runners[i].jockey.isEmpty { existing.runners[i].jockey = new.jockey }
                        if existing.runners[i].trainer.isEmpty { existing.runners[i].trainer = new.trainer }
                    } else {
                        existing.runners.append(new)
                    }
                }
                if existing.distance.isEmpty { existing.distance = incoming.distance }
                if existing.surface.isEmpty { existing.surface = incoming.surface }
                upsert(existing)
                summary.updated += 1
            } else {
                upsert(incoming)
                summary.added += 1
            }
        }
        for (name, runs) in card.runs {
            var any = false
            for run in runs {
                let known = profile(for: name)?.runs ?? []
                if known.contains(where: { cal.isDate($0.date, inSameDayAs: run.date) }) { continue }
                addRun(horse: name, run: run)
                any = true
            }
            if any { summary.horses += 1 }
        }
        return summary
    }
}
