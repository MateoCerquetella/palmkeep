import Foundation

/// Lifetime goals across every battle, campaign and Gauntlet alike. Each pays scrap once.
enum Feat: String, CaseIterable, Identifiable, Codable {
    case firstOut, sweeper, gravity, bowler, returnToSender, netrunner, bountyHunter, chain
    case scavenger, veteran, runner, legend, fullMarks, parry, pitfall
    /// The first two are saved under the names they had when the slingshot threw rocks.
    case firstSpark = "firstStone", overload = "rockfall", handsOff
    case pinball, magnetic
    case hatTrick, safeHands, champion
    case kingslayer, goldRush

    var id: String { rawValue }

    /// The lifetime counter it reads, and the mark to hit.
    var goal: (stat: Lifetime, target: Int) {
        switch self {
        case .firstOut: return (.ringOuts, 1)
        case .sweeper: return (.ringOuts, 50)
        case .gravity: return (.ringOuts, 250)
        case .bowler: return (.strikes, 10)
        case .returnToSender: return (.bombTosses, 5)
        case .netrunner: return (.hacks, 10)
        case .bountyHunter: return (.elites, 10)
        case .chain: return (.bestCombo, 4)
        case .scavenger: return (.supplies, 10)
        case .veteran: return (.wins, 25)
        case .runner: return (.gauntletBest, 5)
        case .legend: return (.gauntletBest, 10)
        case .fullMarks: return (.stars, 36)
        case .parry: return (.interrupts, 3)
        case .pitfall: return (.pitDrops, 10)
        case .firstSpark: return (.shockKills, 1)
        case .overload: return (.shockKills, 50)
        case .handsOff: return (.crawlers, 10)
        case .pinball: return (.bonks, 25)
        case .magnetic: return (.piled, 30)
        case .hatTrick: return (.hatTricks, 1)
        case .safeHands: return (.saves, 10)
        case .champion: return (.ballWins, League.teams.count)
        case .kingslayer: return (.rushBeaten, Siege.warlords.count)
        case .goldRush: return (.rushMedal, Medal.gold.rawValue)
        }
    }

    var title: String {
        switch self {
        case .firstOut: return "OFF THE EDGE"
        case .sweeper: return "TABLE SWEEPER"
        case .gravity: return "GRAVITY'S FRIEND"
        case .bowler: return "BOWLER"
        case .returnToSender: return "RETURN TO SENDER"
        case .netrunner: return "NETRUNNER"
        case .bountyHunter: return "BOUNTY HUNTER"
        case .chain: return "CHAIN REACTION"
        case .scavenger: return "SCAVENGER"
        case .veteran: return "VETERAN"
        case .runner: return "GAUNTLET RUNNER"
        case .legend: return "GAUNTLET LEGEND"
        case .fullMarks: return "FULL MARKS"
        case .parry: return "PARRY"
        case .pitfall: return "DOWN THE HOLE"
        case .firstSpark: return "FIRST SPARK"
        case .overload: return "OVERLOAD"
        case .handsOff: return "HANDS OFF"
        case .pinball: return "PINBALL WIZARD"
        case .magnetic: return "MAGNETIC"
        case .hatTrick: return "HAT TRICK"
        case .safeHands: return "SAFE HANDS"
        case .champion: return "LEAGUE CHAMPION"
        case .kingslayer: return "KINGSLAYER"
        case .goldRush: return "GOLD RUSH"
        }
    }

    var text: String {
        let n = goal.target
        switch self {
        case .firstOut: return "Flick a robot off the board."
        case .sweeper, .gravity: return "Flick \(n) robots off the board."
        case .bowler: return "Bowl \(n) strikes: one flicked robot into two others."
        case .returnToSender: return "Toss \(n) bomb carriers back at their own side."
        case .netrunner: return "Hack \(n) of their robots."
        case .bountyHunter: return "Flick \(n) Gauntlet elites off the board."
        case .chain: return "Flick \(n) robots off the board in a row."
        case .scavenger: return "Grab \(n) supply drops."
        case .veteran: return "Win \(n) battles."
        case .runner, .legend: return "Clear \(n) Gauntlet rounds in one run."
        case .fullMarks: return "Three stars on every campaign level."
        case .parry: return "Stop a boss at its trick with a flick \(n) times."
        case .pitfall: return "Flick \(n) robots down a hole."
        case .firstSpark: return "Take out a robot with a shockbot."
        case .overload: return "Take out \(n) robots with shockbots."
        case .handsOff: return "Get \(n) crawlers off your hands."
        case .pinball: return "Flick \(n) robots into a Bumper."
        case .magnetic: return "Send \(n) robots flying out of a Magnet's pile."
        case .hatTrick: return "Flick in three goals in one Scrap Ball match."
        case .safeHands: return "Keep \(n) shots out of your goal with your hand."
        case .champion: return "Beat all \(n) sides at Scrap Ball."
        case .kingslayer: return "Beat all \(n) warlords in one Boss Rush."
        case .goldRush: return "Win a gold medal in Boss Rush: under \(clockTime(Medal.gold.limit ?? 0))."
        }
    }

    var symbol: String {
        switch self {
        case .firstOut: return "arrow.down.forward.circle.fill"
        case .sweeper: return "wind"
        case .gravity: return "globe.americas.fill"
        case .bowler: return "burst.fill"
        case .returnToSender: return "arrow.uturn.backward.circle.fill"
        case .netrunner: return "antenna.radiowaves.left.and.right"
        case .bountyHunter: return "crown.fill"
        case .chain: return "flame.fill"
        case .scavenger: return "shippingbox.fill"
        case .veteran: return "medal.fill"
        case .runner: return "infinity"
        case .legend: return "trophy.fill"
        case .fullMarks: return "star.circle.fill"
        case .parry: return "hand.raised.fill"
        case .pitfall: return "circle.dashed"
        case .firstSpark: return "hand.pinch.fill"
        case .overload: return "bolt.fill"
        case .handsOff: return "hand.wave.fill"
        case .pinball: return "circle.circle.fill"
        case .magnetic: return "arrow.down.right.and.arrow.up.left"
        case .hatTrick: return "soccerball"
        case .safeHands: return "hand.raised.fingers.spread.fill"
        case .champion: return "trophy.circle.fill"
        case .kingslayer: return "crown.fill"
        case .goldRush: return "stopwatch.fill"
        }
    }

    /// Scrap it pays, once.
    var reward: Int {
        switch self {
        case .firstOut, .firstSpark: return 20
        case .sweeper, .bowler, .returnToSender, .scavenger, .chain, .pitfall, .overload, .handsOff, .pinball, .magnetic, .hatTrick, .safeHands: return 80
        case .netrunner, .bountyHunter, .runner, .veteran, .parry, .kingslayer: return 120
        case .gravity, .legend, .fullMarks, .champion, .goldRush: return 250
        }
    }
}

/// The lifetime numbers feats read.
enum Lifetime: String, Codable {
    /// Added up battle by battle.
    case ringOuts, strikes, bombTosses, hacks, elites, supplies, wins, interrupts, pitDrops, crawlers, bonks, piled, saves, hatTricks
    case shockKills = "rockKills"
    /// Bests and totals read straight off the save.
    case bestCombo, gauntletBest, stars, ballWins, rushBeaten, rushMedal
}

extension Progress {
    func lifetime(_ stat: Lifetime) -> Int {
        switch stat {
        case .gauntletBest: return gauntletBest
        case .stars: return totalStars
        case .ballWins: return ballWins
        case .rushBeaten: return rushBeaten
        case .rushMedal: return rushMedal?.rawValue ?? 0
        default: return counters[stat.rawValue] ?? 0
        }
    }

    /// How far along `feat` is, 0...1.
    func progress(of feat: Feat) -> Double {
        min(1, Double(lifetime(feat.goal.stat)) / Double(feat.goal.target))
    }

    /// Feats met but not yet paid: marks them earned and returns them.
    mutating func claimFeats() -> [Feat] {
        let new = Feat.allCases.filter { !feats.contains($0) && lifetime($0.goal.stat) >= $0.goal.target }
        feats += new
        scrap += new.reduce(0) { $0 + $1.reward }
        return new
    }
}
