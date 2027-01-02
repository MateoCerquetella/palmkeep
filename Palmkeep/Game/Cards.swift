import Foundation
import UIKit

/// What a unit card puts on the board, at card level 1.
struct UnitStats {
    var hp: Float
    var damage: Float
    /// Seconds between attacks.
    var interval: Float
    /// Attack reach from body edge to body edge (meters, board space).
    var range: Float
    /// How far it notices enemies.
    var sight: Float
    var speed: Float
    var count: Int = 1
    var flying = false
    var targetsAir = false
    var buildingsOnly = false
    /// Splash radius around the target (0 = single target).
    var splash: Float = 0
    /// Can't be flicked off the board, only staggered.
    var heavy = false
    /// Model scale relative to the base 5 cm figure.
    var scale: Float = 1
    /// Body radius, for spacing and hits.
    var radius: Float = 0.011
    var ranged: Bool { range > 0.03 }
}

enum CardKind: String, CaseIterable, Identifiable, Codable {
    case troopers, scrappers, hazmat, drones, gunship, crusher, mech, titan, turret, orbital, emp, hack, buzzsaw, bumper, magnet

    var id: String { rawValue }

    enum Role { case unit, building, spell }

    var role: Role {
        switch self {
        case .turret, .bumper: return .building
        case .orbital, .emp, .hack, .buzzsaw, .magnet: return .spell
        default: return .unit
        }
    }

    /// Not only on your half.
    var goesAnywhere: Bool { role == .spell || self == .bumper }

    var cost: Int {
        switch self {
        case .scrappers, .buzzsaw, .bumper: return 2
        case .troopers, .drones, .emp, .magnet: return 3
        case .hazmat, .turret, .orbital, .hack: return 4
        case .crusher, .gunship: return 5
        case .mech: return 6
        case .titan: return 8
        }
    }

    enum Rarity { case common, rare, epic, legendary }

    var rarity: Rarity {
        switch self {
        case .troopers, .scrappers, .drones: return .common
        case .hazmat, .turret, .emp, .buzzsaw, .bumper: return .rare
        case .crusher, .orbital, .mech, .hack, .gunship, .magnet: return .epic
        case .titan: return .legendary
        }
    }

    func title(for team: Team = .player) -> String {
        switch (self, team) {
        case (.troopers, .player): return "Troopers"
        case (.troopers, .enemy): return "Gunbots"
        case (.scrappers, _): return "Scrappers"
        case (.hazmat, _): return "Hazmat"
        case (.drones, _): return "Drones"
        case (.gunship, .player): return "Gunship"
        case (.gunship, .enemy): return "Raider Ship"
        case (.crusher, _): return "Crusher"
        case (.mech, _): return "Mech"
        case (.titan, .player): return "Titan"
        case (.titan, .enemy): return "Overlord"
        case (.turret, _): return "Turret"
        case (.orbital, _): return "Orbital"
        case (.emp, _): return "EMP"
        case (.hack, _): return "Hack"
        case (.buzzsaw, _): return "Buzzsaw"
        case (.bumper, _): return "Bumper"
        case (.magnet, _): return "Magnet"
        }
    }

    /// One short line for the deck screen.
    var blurb: String {
        switch self {
        case .troopers: return "Three riflemen. Hit ground and air."
        case .scrappers: return "Four fast, cheap brawlers."
        case .hazmat: return "Flamer. Melts swarms."
        case .drones: return "Two flying gunners. Only ranged hits them."
        case .gunship: return "Spaceship. Flies over the fight, strafes ground and air."
        case .crusher: return "Tank. Goes straight for buildings."
        case .mech: return "Walking cannon with splash."
        case .titan: return "Legendary. A fortress on legs."
        case .turret: return "Gun turret for your half. 35 s."
        case .orbital: return "Beam from orbit. Big area damage."
        case .emp: return "Stuns everything in range."
        case .hack: return "Takes over their biggest robot in range."
        case .buzzsaw: return "A saw blade rolls down the board. Knocks robots back."
        case .bumper: return "Throws back whoever touches it. Flick a robot into it for energy."
        case .magnet: return "Drags their robots into a pile. Then flick it."
        }
    }

    var symbol: String {
        switch self {
        case .troopers: return "person.3.fill"
        case .scrappers: return "ant.fill"
        case .hazmat: return "flame.fill"
        case .drones: return "airplane"
        case .gunship: return "airplane.circle.fill"
        case .crusher: return "shield.lefthalf.filled"
        case .mech: return "figure.stand"
        case .titan: return "crown.fill"
        case .turret: return "scope"
        case .orbital: return "sun.max.fill"
        case .emp: return "bolt.circle.fill"
        case .hack: return "antenna.radiowaves.left.and.right"
        case .buzzsaw: return "gearshape.fill"
        case .bumper: return "circle.circle.fill"
        case .magnet: return "arrow.down.right.and.arrow.up.left"
        }
    }

    /// The model each side fields: the same robots in its own colour, but for the rifle squads and the gunships.
    func artName(for team: Team) -> String {
        switch self {
        case .troopers: return team == .player ? "Trooper" : "Gunbot"
        case .scrappers: return "Scrapper"
        case .hazmat: return "Hazmat"
        case .drones: return "Drone"
        case .gunship: return team == .player ? "ShipPlayer" : "ShipEnemy"
        case .crusher: return "Crusher"
        case .mech: return "Mech"
        case .titan: return "Overlord"
        case .turret: return "Turret"
        case .bumper: return "Bumper"
        case .magnet: return "Magnet"
        case .orbital, .emp, .hack, .buzzsaw: return ""
        }
    }

    var stats: UnitStats {
        switch self {
        case .troopers:
            return UnitStats(hp: 90, damage: 14, interval: 0.85, range: 0.075, sight: 0.11, speed: 0.034,
                             count: 3, targetsAir: true, radius: 0.009)
        case .scrappers:
            return UnitStats(hp: 56, damage: 12, interval: 0.6, range: 0.014, sight: 0.09, speed: 0.055,
                             count: 4, scale: 0.85, radius: 0.009)
        case .hazmat:
            return UnitStats(hp: 210, damage: 14, interval: 0.45, range: 0.035, sight: 0.1, speed: 0.032,
                             splash: 0.03, scale: 1.05, radius: 0.011)
        case .drones:
            return UnitStats(hp: 95, damage: 12, interval: 0.9, range: 0.06, sight: 0.11, speed: 0.042,
                             count: 2, flying: true, targetsAir: true, radius: 0.01)
        case .gunship:
            return UnitStats(hp: 560, damage: 34, interval: 1.0, range: 0.07, sight: 0.12, speed: 0.03,
                             flying: true, targetsAir: true, splash: 0.02, heavy: true, scale: 1.05, radius: 0.016)
        case .crusher:
            return UnitStats(hp: 1000, damage: 80, interval: 1.4, range: 0.026, sight: 0.12, speed: 0.024,
                             buildingsOnly: true, heavy: true, scale: 1.5, radius: 0.017)
        case .mech:
            return UnitStats(hp: 620, damage: 48, interval: 1.3, range: 0.07, sight: 0.11, speed: 0.026,
                             splash: 0.03, heavy: true, scale: 1.3, radius: 0.015)
        case .titan:
            return UnitStats(hp: 2100, damage: 95, interval: 1.6, range: 0.028, sight: 0.11, speed: 0.019,
                             splash: 0.035, heavy: true, scale: 2.1, radius: 0.024)
        case .turret:
            return UnitStats(hp: 520, damage: 20, interval: 0.6, range: 0.11, sight: 0.11, speed: 0,
                             targetsAir: true, heavy: true, scale: 1, radius: 0.016)
        case .bumper:
            // (Its damage is what a throw does, and its interval how long it needs for the next.)
            return UnitStats(hp: 420, damage: 25, interval: 0.9, range: 0.014, sight: 0.014, speed: 0, heavy: true, radius: 0.021)
        case .magnet:
            return UnitStats(hp: 1, damage: 0, interval: 1, range: 0, sight: 0, speed: 0, radius: 0.024)
        case .orbital, .emp, .hack, .buzzsaw:
            return UnitStats(hp: 1, damage: 0, interval: 1, range: 0, sight: 0, speed: 0)
        }
    }

    /// Spells: radius, damage, and stun seconds.
    var spell: (radius: Float, damage: Float, stun: Float) {
        switch self {
        case .orbital: return (0.055, 260, 0)
        case .emp: return (0.065, 45, 2.6)
        // Radius; the hack's seconds are Tuning.hackTime.
        case .hack: return (0.06, 0, 0)
        // Half the width of the path it rolls; it doesn't stun.
        case .buzzsaw: return (0.018, 120, 0)
        // What's in reach of it slides in (Tuning.magnetTime).
        case .magnet: return (0.105, 0, 0)
        default: return (0, 0, 0)
        }
    }

    /// Seconds a building stands before its power runs out.
    var lifetime: Float { self == .bumper ? 30 : 35 }
    /// Structures take this share of spell damage.
    static let spellStructureShare: Float = 0.4
}

/// What a card gains at `CardKind.modLevel`: something it does, not just bigger numbers, so an
/// upgrade shows on the board.
struct CardMod {
    let name: String
    let text: String
}

extension CardKind {
    /// The card level that switches its mod on.
    static let modLevel = 3

    var mod: CardMod {
        switch self {
        case .troopers: return CardMod(name: "Fourth Man", text: "Four riflemen instead of three.")
        case .scrappers: return CardMod(name: "Scrap Bombs", text: "Each one bursts when it's destroyed.")
        case .hazmat: return CardMod(name: "Napalm", text: "What it hits keeps burning.")
        case .drones: return CardMod(name: "Payload", text: "Drops a bomb when it's shot down.")
        case .gunship: return CardMod(name: "Salvo", text: "Every third volley fires at two more targets.")
        case .crusher: return CardMod(name: "Battering Ram", text: "Its first hit on each building does triple damage.")
        case .mech: return CardMod(name: "Eject", text: "Its pilot jumps out and fights on when it falls.")
        case .titan: return CardMod(name: "Quake", text: "Every third blow stuns robots around it.")
        case .turret: return CardMod(name: "Overclock", text: "Fires faster and lasts 15 s longer.")
        case .orbital: return CardMod(name: "Aftershock", text: "A second beam hits the same spot.")
        case .emp: return CardMod(name: "Overload", text: "Wider, and stuns a second longer.")
        case .hack: return CardMod(name: "Rewire", text: "The hacked robot hits harder and stays yours longer.")
        case .buzzsaw: return CardMod(name: "Serrated", text: "A wider blade that rolls further.")
        case .bumper: return CardMod(name: "Kickback", text: "Throws them twice as far, even off the edge.")
        case .magnet: return CardMod(name: "Discharge", text: "Reaches further, and zaps them all as it lets go.")
        }
    }
}

/// A side's base buildings.
struct StructureStats {
    var hp: Float
    var damage: Float
    var interval: Float
    var range: Float

    static let turret = StructureStats(hp: 1050, damage: 22, interval: 0.8, range: 0.115)
    static let core = StructureStats(hp: 1900, damage: 30, interval: 0.9, range: 0.11)
}
