import Foundation
import simd

extension Tuning {
    /// Scrap Ball: goals to win a match, and how long one lasts.
    static let ballGoals = 5
    static let ballTime: Float = 120
    /// The ball is a shockbot, this much bigger.
    static let ballScale: Float = 1.5
    static let ballRadius: Float = shockbotRadius * ballScale
    /// What rolling takes off its speed every second (board m/s), and what's left of it after the boards and after the deck.
    static let ballDrag: Float = 0.34
    static let ballBounce: Float = 0.74
    static let ballHop: Float = 0.42
    /// Off your finger: its speed for a flick's power, how much of that goes up, and the most it ever does (board m/s).
    static let ballFlick: Float = 0.62
    static let ballLoft: Float = 0.13
    static let ballTop: Float = 1.9
    /// What's left of it off a robot, and through one (a charged shot goes through them all, and stays charged this long).
    static let ballBlock: Float = 0.45
    static let ballThrough: Float = 0.7
    static let ballHot: Float = 1.2
    /// One too heavy to throw reels this long instead, and this far (seconds, board metres): time enough for a shot past it.
    static let ballStagger: Float = 1.6
    static let ballShove: Float = 0.03
    /// Another robot comes on for one that's off the board after this long, and it's so long from a goal to the next kick-off (seconds).
    static let ballBench: Float = 4
    static let ballRestart: Float = 2.8
    /// A shot of yours bends this much at their goal, at most, to go in past the keeper (board metres). A finger isn't a ruler.
    static let ballForgive: Float = 0.045
    /// It takes a keeper this long to see where a shot is going (seconds).
    static let ballSeen: Float = 0.2
    /// How near your finger has to come to it to flick it, next to what a robot needs (board metres), and how near a hand that saves.
    static let ballGrace: Float = 0.01
    static let ballHand: Float = 0.014
    /// Your own robots keep out of the way of your shot this long (seconds).
    static let ballDuck: Float = 1.1
    /// In one place this long, it gets bored.
    static let ballBored: Float = 3.5
    /// A robot shoots from this near the other goal (board metres). Further out it runs with the ball.
    static let ballRange: Float = 0.34
    /// How fast it goes when one's running with it.
    static let ballDribble: Float = 0.3
}

/// A match under way.
struct BallMatch: Equatable {
    /// Who you're up against: the league's first is 0.
    let foe: Int
    var you = 0, them = 0
    /// Level when the time was up: the next goal wins, and both keepers have left.
    var golden = false
    /// Goals off your own finger.
    var yours = 0

    var team: BallTeam { League.teams[foe] }
}

/// A side in the league.
struct BallTeam {
    let name: String
    /// What's the matter with them.
    let brief: String
    /// Who runs about, and who stands in goal. (For the titan: the Overlord.)
    let field: [CardKind]
    let keeper: CardKind
    /// How fast they run and how fast the keeper slides (board m/s), how hard they shoot, and how far off that can be (radians).
    let pace: Float
    let reach: Float
    let shot: Float
    let miss: Float
}

/// Five sides, each better than the one before. Win and you meet the next.
enum League {
    /// Yours.
    static let yours = BallTeam(name: "Your crew", brief: "", field: [.troopers, .troopers], keeper: .crusher,
                                pace: 0.115, reach: 0.11, shot: 0.55, miss: 0.5)

    /// The mode's level id, clear of all the others'.
    static let levelID = 3000
    /// Win this mission to get in.
    static let unlockLevel = 1

    static let teams: [BallTeam] = [
        BallTeam(name: "Rust Buckets", brief: "Slow, and they shoot at anything.", field: [.scrappers, .scrappers], keeper: .troopers,
                 pace: 0.09, reach: 0.055, shot: 0.6, miss: 0.34),
        BallTeam(name: "Loose Screws", brief: "Three up front, and nobody at the back.", field: [.scrappers, .scrappers, .troopers], keeper: .troopers,
                 pace: 0.11, reach: 0.075, shot: 0.68, miss: 0.26),
        BallTeam(name: "Hot Heads", brief: "Quick, with a keeper you can't throw.", field: [.hazmat, .hazmat], keeper: .crusher,
                 pace: 0.13, reach: 0.07, shot: 0.78, miss: 0.2),
        BallTeam(name: "Heavy Metal", brief: "Too heavy to flick off. Go round them.", field: [.crusher, .crusher, .scrappers], keeper: .mech,
                 pace: 0.12, reach: 0.085, shot: 0.88, miss: 0.16),
        BallTeam(name: "Upper Management", brief: "The Overlord keeps goal. Of course it does.", field: [.scrappers, .hazmat, .troopers], keeper: .titan,
                 pace: 0.145, reach: 0.095, shot: 0.95, miss: 0.12),
    ]

    static func level(_ foe: Int) -> Level {
        let team = teams[foe]
        return Level(id: levelID, name: "Scrap Ball", district: 0, enemyDeck: Array(Set(team.field + [team.keeper])).sorted { $0.rawValue < $1.rawValue },
                     ai: AIProfile(style: .balanced, income: 1, reaction: 1, pushAt: 7), toughness: 1, brief: team.brief)
    }

    /// Scrap for a match.
    static func scrap(won: Bool, by goals: Int, firstTime: Bool, last: Bool) -> Int {
        won ? 50 + 15 * goals + (firstTime ? last ? 300 : 100 : 0) : 15
    }
}

extension Progress {
    var ballOpen: Bool { (stars[League.unlockLevel] ?? 0) > 0 }
    /// Who's next: the first side you haven't beaten, or the champions again.
    var ballNext: Int { min(ballWins, League.teams.count - 1) }
    var isChampion: Bool { ballWins >= League.teams.count }
}

/// The field: boards all round with their corners cut off, and a goal in the middle of each end.
enum BallField {
    /// Half a goal's mouth, its bar's height and how deep it is, as modelled (tools/assets/own_play.py).
    static let goalHalf: Float = 0.065
    static let goalHigh: Float = 0.046
    static let goalDeep: Float = 0.036
    /// Half a post's width, and where the boards begin beside it.
    static let post: Float = 0.006
    static let goalSide: Float = 0.077
    /// How much of each corner is cut off.
    static let corner: Float = 0.055
    static let boardThick: Float = 0.007

    /// From the middle to the boards, and to the goal lines.
    static var halfX: Float { Layout.halfWidth - boardThick }
    static let line: Float = Layout.halfDepth - 0.026

    /// Where that side's goal is.
    static func goal(of team: Team) -> SIMD3<Float> { SIMD3<Float>(0, 0, -team.forward * line) }

    /// Where that side's `k`th of `n` belongs, and its keeper.
    static func post(_ k: Int, of n: Int, _ team: Team) -> SIMD3<Float> {
        let yours = n < 3 ? [SIMD3<Float>(-0.07, 0, 0.1), SIMD3<Float>(0.07, 0, 0.14)]
                          : [SIMD3<Float>(0, 0, 0.09), SIMD3<Float>(-0.1, 0, 0.17), SIMD3<Float>(0.1, 0, 0.17)]
        return yours[k] * SIMD3<Float>(-team.forward, 1, -team.forward)
    }
    static func keeperPost(_ team: Team) -> SIMD3<Float> { goal(of: team) + SIMD3<Float>(0, 0, team.forward * 0.032) }

    /// The nearest place to `p` a robot `r` wide can stand.
    static func inside(_ p: SIMD3<Float>, radius r: Float) -> SIMD3<Float> {
        var p = p
        p.x = min(max(p.x, -halfX + r), halfX - r)
        p.z = min(max(p.z, -line + r), line - r)
        let over = (abs(p.x) + abs(p.z) - (halfX + line - corner)) / Float(2).squareRoot() + r
        if over > 0 { p -= simd_normalize(SIMD3<Float>(p.x < 0 ? -1 : 1, 0, p.z < 0 ? -1 : 1)) * over }
        return p
    }

    /// What the ball runs into at `p`: how deep it's in, and which way out. Nil in the clear. (`p`: the ball's middle.)
    static func wall(at p: SIMD3<Float>, radius r: Float) -> (out: SIMD3<Float>, depth: Float)? {
        var hit: (out: SIMD3<Float>, depth: Float)?
        func meet(_ out: SIMD3<Float>, _ depth: Float) { if depth > hit?.depth ?? 0 { hit = (out, depth) } }
        let sx: Float = p.x < 0 ? -1 : 1, sz: Float = p.z < 0 ? -1 : 1, x = abs(p.x), z = abs(p.z)
        if z > line, x < goalHalf, p.y < goalHigh {
            // In the goal: its sides, and its net.
            meet(SIMD3<Float>(-sx, 0, 0), x + r - goalHalf)
            meet(SIMD3<Float>(0, 0, -sz), z + r * 0.8 - line - goalDeep)
            return hit
        }
        meet(SIMD3<Float>(-sx, 0, 0), x + r - halfX)
        meet(simd_normalize(SIMD3<Float>(-sx, 0, -sz)), (x + z - (halfX + line - corner)) / Float(2).squareRoot() + r)
        // The boards at the end, and over the goal its bar.
        if x > goalHalf + post || p.y + r > goalHigh + post { meet(SIMD3<Float>(0, 0, -sz), z + r - line) }
        // A post is round.
        let off = SIMD2<Float>(p.x - sx * (goalHalf + post), p.z - sz * line), far = simd_length(off)
        if far > 1e-4 { meet(SIMD3<Float>(off.x, 0, off.y) / far, post + r - far) }
        return hit
    }

    /// The boards: each one's middle, which way it faces, and how long it is.
    static var boards: [(at: SIMD3<Float>, out: SIMD3<Float>, length: Float)] {
        var all: [(SIMD3<Float>, SIMD3<Float>, Float)] = []
        let x = halfX + boardThick / 2, z = line + boardThick / 2
        func run(from a: SIMD3<Float>, to b: SIMD3<Float>, facing out: SIMD3<Float>) {
            let length = simd_distance(a, b), n = max(1, Int((length / 0.1).rounded()))
            for k in 0..<n { all.append((a + (b - a) * ((Float(k) + 0.5) / Float(n)), out, length / Float(n))) }
        }
        for sx in [Float(-1), 1] {
            // Half a side each, so that one half is yours and the other theirs.
            run(from: SIMD3<Float>(sx * x, 0, -(line - corner)), to: SIMD3<Float>(sx * x, 0, 0), facing: SIMD3<Float>(-sx, 0, 0))
            run(from: SIMD3<Float>(sx * x, 0, 0), to: SIMD3<Float>(sx * x, 0, line - corner), facing: SIMD3<Float>(-sx, 0, 0))
            for sz in [Float(-1), 1] {
                run(from: SIMD3<Float>(sx * goalSide, 0, sz * z), to: SIMD3<Float>(sx * (halfX - corner), 0, sz * z), facing: SIMD3<Float>(0, 0, -sz))
                run(from: SIMD3<Float>(sx * (halfX - corner), 0, sz * z), to: SIMD3<Float>(sx * x, 0, sz * (line - corner)),
                    facing: simd_normalize(SIMD3<Float>(-sx, 0, -sz)))
            }
        }
        return all
    }
}
