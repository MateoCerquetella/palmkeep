import Foundation

/// Feats: small goals that reward playing with flair. Earned once, kept across runs, shown in the
/// launcher. None are earned during training.
enum Feat: String, CaseIterable, Identifiable {
    case overboard, strike, unearthed, massBanish, chain8, master, untouched, warlord, victory, unbreakable, endless10
    case skyShot, turncoat

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overboard: return "Over the Edge"
        case .strike: return "Strike!"
        case .unearthed: return "Unearthed"
        case .massBanish: return "Mass Banishment"
        case .chain8: return "Rampage"
        case .master: return "Master Builder"
        case .untouched: return "Not a Scratch"
        case .warlord: return "Warlord Felled"
        case .victory: return "The Keep Stands"
        case .unbreakable: return "Unbreakable"
        case .endless10: return "Endless Ten"
        case .skyShot: return "Out of the Sky"
        case .turncoat: return "Turncoat"
        }
    }

    var detail: String {
        switch self {
        case .overboard: return "Throw a raider off the table."
        case .strike: return "Bowl one thrown raider into three others."
        case .unearthed: return "Slam or flick a Digger out of its tunnel."
        case .massBanish: return "Banish five raiders with a single Ward."
        case .chain8: return "Rout eight raiders in one chain."
        case .master: return "Raise a defense to rank 3."
        case .untouched: return "Clear wave 3 or later without the keep taking a hit."
        case .warlord: return "Defeat a Warlord."
        case .victory: return "Win the campaign."
        case .unbreakable: return "Win the campaign on Warlord difficulty."
        case .endless10: return "Clear endless wave 10."
        case .skyShot: return "Shoot a kite raider down with your longbow."
        case .turncoat: return "Cup a raider between your palms and turn it to your side."
        }
    }

    var symbol: String {
        switch self {
        case .overboard: return "arrow.up.forward"
        case .strike: return "circle.grid.cross.fill"
        case .unearthed: return "mountain.2.fill"
        case .massBanish: return "triangle.fill"
        case .chain8: return "flame.fill"
        case .master: return "star.fill"
        case .untouched: return "shield.lefthalf.filled"
        case .warlord: return "crown.fill"
        case .victory: return "flag.fill"
        case .unbreakable: return "trophy.fill"
        case .endless10: return "infinity"
        case .skyShot: return "scope"
        case .turncoat: return "arrow.triangle.2.circlepath"
        }
    }

    static func load() -> Set<Feat> {
        Set((UserDefaults.standard.stringArray(forKey: Prefs.feats) ?? []).compactMap(Feat.init(rawValue:)))
    }

    static func save(_ feats: Set<Feat>) {
        UserDefaults.standard.set(feats.map(\.rawValue).sorted(), forKey: Prefs.feats)
    }
}

extension GameController {
    /// Marks a feat as earned (once, never in training) and celebrates it.
    func earn(_ feat: Feat) {
        guard phase != .tutorial, !feats.contains(feat) else { return }
        feats.insert(feat)
        if GameController.persistsProgress { Feat.save(feats) }
        // Several at once (say, Victory, Unbreakable and Not a Scratch): announce them in turn.
        if latestFeat == nil {
            latestFeat = feat
            latestFeatTimer = 5
        } else {
            pendingFeats.append(feat)
        }
        // The HUD names the feat; on the board, just a burst of gold over the keep's flag.
        effects.puff(at: Arena.keepCenter + SIMD3<Float>(0, 0.2, 0), color: Models.gold, count: 14, size: 0.003)
        play(.chain)
    }

    func tickFeatToast(dt: Float) {
        guard latestFeat != nil else { return }
        latestFeatTimer -= dt
        guard latestFeatTimer <= 0 else { return }
        if pendingFeats.isEmpty {
            latestFeat = nil
        } else {
            latestFeat = pendingFeats.removeFirst()
            latestFeatTimer = 4
        }
    }
}
