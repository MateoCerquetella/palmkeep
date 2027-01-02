import Foundation
import RealityKit
import UIKit
import simd

extension GameController {
    // MARK: - Level setup

    /// Puts both bases on the board and waits on the brief (phase `.ready`).
    func prepareLevel(_ id: Int) {
        bankResult()
        // A lost Gauntlet run can't be replayed from the round it ended on.
        if let run = gauntlet, run.over { gauntlet = run.restarted }
        clearBattlefield()
        levelID = id
        result = nil
        boardSettingsOpen = false
        paused = false
        overtime = false
        countdown = nil
        endTimer = nil
        playerStars = 0
        enemyStars = 0
        starsShown = 0
        battleTime = 0
        secondsLeft = Int(Tuning.battleLength)
        energy = min(Tuning.maxEnergy, Tuning.startEnergy + 3 * Float(augments(.hotStart)))
        energyShown = Double(energy)
        flickCharges = maxFlickCharges
        flickTimer = 0
        flickRefill = 0
        fistCharge = 0
        stats = BattleStats()
        combo = 0
        comboTimer = 0
        removeSupply()
        nextSupply = Tuning.firstSupply
        endEvent()
        clearSkyway()
        lastEvent = nil
        nextEvent = gauntlet?.twist == .storm ? Tuning.stormFirst : Tuning.firstEvent
        updateChallenge()
        bossSpawned = false
        bossUp = nil
        drainWait = 0
        roomStats = RoomStats()
        nextBreach = Tuning.firstBreach
        nextNest = Tuning.firstNest
        nextPod = Tuning.firstPod
        nextCrawlers = Tuning.firstCrawlers
        room = scanRoom()
        structureHealth = Array(repeating: 1, count: 6)
        baseLeft = BaseLeft()
        hand = [nil, nil, nil, nil]
        nextCard = nil
        tutorialStep = nil
        // Last Stand has no enemy base: they come through a gate instead. Scrap Ball has goals.
        if ball == nil {
            Profile.measure("bases") { for team in [Team.player, .enemy] where team == .player || siege == nil { buildBase(team) } }
            Profile.measure("sling") { buildSling() }
        }
        applyBulwark()
        rollMap(seed: nextMapSeed)
        Profile.measure("arena") { buildArena() }
        ai = EnemyAI(level: level)
        siegeGate = nil
        if lab { setUpLab() }
        setUpSiege()
        setUpBall()
        phase = .ready
        handles?.isEnabled = true
        showZones(false)
        layoutPanels()
        warmUp()
        sendHeralds()
    }

    /// Builds every model this battle can spawn (the team tint, the trimmed clips) while the
    /// brief is up, so the first robot of each kind doesn't stall a frame mid-fight.
    func warmUp() {
        guard board != nil else { return }
        let yours = ball == nil ? progress.activeDeck : League.yours.field + [League.yours.keeper]
        var cards: [(CardKind, Team)] = yours.map { ($0, .player) } + level.enemyDeck.map { ($0, .enemy) }
        // What comes in from the room: breach scrappers and drones, snipers, pod gunbots.
        if breachesOn || nestsOn || podsOn { cards += [(.scrappers, .enemy), (.drones, .enemy), (.troopers, .enemy)] }
        warmRack?.removeFromParent()
        let rack = Entity()
        rack.name = "warmRack"
        // RealityKit prepares a model's meshes and materials when it first enters the scene, so
        // put one of each in: shrunk to nothing, under the table, until the fight starts.
        rack.position = SIMD3<Float>(0, -0.05, 0)
        rack.scale = SIMD3<Float>(repeating: 0.001)
        Profile.measure("warmUp") {
            Profile.measure("sounds") { sounds.preloadAll() }
            // One of each robot now, so RealityKit prepares it too. The rest of a squad comes a robot at a time (`restock`).
            stockPlan = [:]
            for (card, team) in cards where card.role == .unit {
                stockPlan[Self.stockKey(card, team)] = (card, team, nil, Self.squad(card, modded: true))
            }
            if crawlersCome { stockPlan["Crawler"] = (.scrappers, .enemy, "Crawler", 3) }
            for boss in bossesToCome { stockPlan[boss.artName] = (.titan, .enemy, boss.artName, 1) }
            for (key, plan) in stockPlan {
                if unitStock[key, default: []].isEmpty {
                    unitStock[key] = [Profile.measure("stock \(key)") { Models.unit(plan.card, team: plan.team, art: plan.art) }]
                }
                for model in unitStock[key] ?? [] { rack.addChild(model.root) }
            }
            if (level.isBoss || podsOn), let pod = Art.instance("PropPod") {
                Art.tint(pod, to: Palette.red)
                rack.addChild(pod)
            }
            // The first supply drop, and a fallen tower's wreck.
            rack.addChild(Self.supplyCrate())
            if let wreck = Art.instance("Wreck") { rack.addChild(wreck) }
            // What a card is before it lands.
            let light = Models.unit(.troopers, team: .player).root
            Hologram.make(light, Palette.cyan)
            rack.addChild(light)
            // The room's pieces: a breach's portal (its material is the costliest to prepare),
            // a sniper's crates and a climber's hook.
            // Renamed, so nothing looking up the live ones finds these.
            // The portal is built at this board's breach size and kept: the first breach of the
            // fight opens with it instead of building one in that frame.
            if breachesOn {
                let r = Tuning.breachSize / 2 / max(boardScale, 0.01)
                let portal = Profile.measure("portal") { Models.breachPortal(radius: r) }
                sparePortal = (portal, r, portal.name)
                portal.name = "warmPortal"
                rack.addChild(portal)
            }
            if nestsOn, let crate = Art.instance("SupplyCrate", team: .enemy) { rack.addChild(crate) }
            if level.district >= 1 || lab {
                let hook = Models.climbHook().root
                hook.name = "warmHook"
                rack.addChild(hook)
            }
            Models.add(rack, Models.sphere(0.0028), Models.glow(Palette.gold), at: .zero)
            // Every mesh the effects use, so the first explosion or spell builds nothing.
            let scrap = (0..<3).map { Models.scrap($0) }
            for mesh in [Models.box(1, 1, 3), Models.box(0.0008, 0.0008, 1)] + scrap {
                Models.add(rack, mesh, Models.glow(Palette.orange), at: .zero)
            }
            Profile.measure("sprites") { for sample in Sprites.samples() { Models.add(rack, sample.mesh, sample.material, at: .zero) } }
            // And the pieces themselves, ready in the pool: cards, sparks, streaks of lightning and scrap.
            Profile.measure("effects pool") { effects.stock(cards: 50, [(Models.box(1, 1, 3), 32), (Models.box(0.0008, 0.0008, 1), 24)] + scrap.map { ($0, 7) }) }
            for team in [Team.player, .enemy] {
                rack.addChild(Models.bolt(team.color))
                rack.addChild(Models.shell(team.color))
            }
            if progress.activeDeck.contains(.bumper) { rack.addChild(Models.bumper(.player).root) }
            if progress.activeDeck.contains(.magnet) { rack.addChild(Models.magnet(.player).root) }
            if progress.activeDeck.contains(.buzzsaw) || level.enemyDeck.contains(.buzzsaw) {
                rack.addChild(Models.buzzsaw(.player, radius: Tuning.sawBlade, halfWidth: CardKind.buzzsaw.spell.radius).root)
            }
        }
        board?.addChild(rack)
        warmRack = rack
        // The first label of a fight is a SwiftUI view built from scratch (79 ms in the simulator,
        // right as the countdown starts): build one of each kind now, invisible, and let it expire.
        // (One after the other: a big one takes the place of the last.)
        for (k, style) in [Popup.Style.callout, .banner, .headline].enumerated() {
            effects.later(Float(k) * 0.4) { [weak self] in
                guard let self, self.phase == .ready else { return }
                let id = self.popup("Ready", at: SIMD3<Float>(0, -0.2, 0), style: style, detail: "warm-up", life: 0.3)
                self.popupAnchors[id]?.entity.components.set(OpacityComponent(opacity: 0))
            }
        }
    }

    /// Builds one of the robots the stock is short of. They used to be built when they were wanted: four at once in the frame a card
    /// landed, which you could see.
    func restock() {
        restockIn -= 1
        guard restockIn <= 0, let (key, plan) = stockPlan.first(where: { unitStock[$0.key, default: []].count < $0.value.count }) else { return }
        restockIn = phase == .battle ? 6 : 2
        let model = Profile.measure("restock \(key)") { Models.unit(plan.card, team: plan.team, art: plan.art) }
        warmRack?.addChild(model.root)
        unitStock[key, default: []].append(model)
    }

    func buildBase(_ team: Team) {
        guard let board else { return }
        for lane in [0, 2] {
            let made = Models.tower(team)
            let s = StructureStats.turret
            let stats = UnitStats(hp: s.hp, damage: s.damage, interval: s.interval, range: s.range, sight: s.range,
                                  speed: 0, targetsAir: true, heavy: true, radius: 0.02)
            let tower = Combatant(team: team, role: .tower(lane: lane), card: nil, stats: stats, lane: lane,
                                  entity: made.root, visual: made.root)
            tower.head = made.head
            tower.puppet = made.puppet
            tower.puppet?.loop(.idle)
            tower.state = .attacking
            made.root.position = Layout.turretSpot(team, lane: lane)
            made.head.orientation = yawRotation(team == .player ? .pi : 0)
            made.root.addChild(Models.shade(0.046, 0.046))
            board.addChild(made.root)
            combatants.append(tower)
        }
        let made = Models.core(team)
        let s = StructureStats.core
        let stats = UnitStats(hp: s.hp, damage: s.damage, interval: s.interval, range: s.range, sight: s.range,
                              speed: 0, targetsAir: true, heavy: true, radius: 0.04)
        let core = Combatant(team: team, role: .core, card: nil, stats: stats, lane: 1, entity: made.root, visual: made.root)
        core.head = made.heart
        core.state = .attacking
        made.root.position = Layout.coreSpot(team)
        made.root.addChild(Models.shade(0.103, 0.1))
        board.addChild(made.root)
        combatants.append(core)
    }

    /// Removes every unit, building, shot and effect.
    func clearBattlefield() {
        for c in combatants {
            if c.isBoss { dropTrick(c) }
            // Two that were punching each other would keep each other for good.
            c.blow = nil
            c.entity.removeFromParent()
        }
        combatants.removeAll()
        for p in projectiles { p.entity.removeFromParent() }
        projectiles.removeAll()
        pendingSpells.removeAll()
        clearSaws()
        clearMagnets()
        clearSling()
        closeBreach(sealed: false)
        clearClosedBreaches()
        clearTrophy()
        clearStars()
        clearHeralds()
        clearPrize()
        clearNest()
        clearPods()
        clearPitch()
        board?.children.filter { ["wreck", "breach", "nest", "pod", "podHatch", "podMarker", "sniperSight", "climbHook", "gate"].contains($0.name) }
            .forEach { $0.removeFromParent() }
        effects.clear()
        for slot in cards { slot?.root.removeFromParent() }
        cards = [nil, nil, nil, nil]
        nextCardEntity?.removeFromParent()
        nextCardEntity = nil
        ghost?.root.removeFromParent()
        ghost = nil
        endTutorial()
        for p in popups { removePopup(p.id) }
        slowMo = (0, 1)
    }

    // MARK: - Starting

    /// The Fight button.
    func startBattle() {
        guard phase == .ready, board != nil else { return }
        letGoOfBoard()
        warmRack?.removeFromParent()
        warmRack = nil
        dismissHeralds()
        phase = .battle
        resetStrain()
        fightsPlayed += 1
        handles?.isEnabled = false
        // ARKit may have found more of the room since the board went down.
        room = scanRoom()
        countdown = 3
        countdownTimer = Tuning.countdown
        if ball == nil { dealHand() }
        layoutPanels()
        popup("3", at: SIMD3<Float>(0, 0.09, 0.02), style: .banner, tone: .white, life: 1)
        play(.countdown, at: .zero)
        powerUp()
        if lessonAhead {
            beginTutorial()
        } else if ball != nil {
            let hands = tracking.handTrackingAvailable
            headline("FIRST TO \(Tuning.ballGoals)", tone: .white, detail: hands ? "Flick the ball into their goal" : "Look at the ball and pinch to shoot", life: Tuning.countdown)
            if hands && !Prefs.bool(Prefs.usedBall, default: false) { remind(.flick, "FLICK THE BALL", "As often as you like.", life: 12) }
        } else {
            // Where you are and its one rule, while the board counts down.
            headline(mapLayout.name, tone: .white, detail: mapLayout.note, life: Tuning.countdown)
            // Until you've shot one: what's on top of your core.
            if !Prefs.bool(Prefs.usedSling, default: false) { remind(.sling, "SLINGSHOT", Self.slingHint, life: 9) }
        }
    }

    /// The bases come to life through the countdown: the cores on 3, then the towers, yours an instant before theirs.
    private func powerUp() {
        for c in combatants where c.isBaseBuilding {
            let core = c.role == .core
            effects.later((core ? 0.15 : c.position.x < 0 ? 1.1 : 1.4) + (c.team == .enemy ? 0.12 : 0)) { [weak self] in
                guard let self, c.isAlive else { return }
                c.squash = Combatant.squashTime
                effects.beamIn(at: c.position, color: c.team.color, radius: core ? 0.05 : 0.034, height: core ? 0.2 : 0.16)
                play(.build, at: c.position)
            }
        }
    }

    func retry() { prepareLevel(levelID) }

    /// A fresh Gauntlet run from round one: a random one, or today's shared Daily Run.
    func startGauntlet(daily: Bool = false) {
        guard progress.gauntletOpen else { return }
        let day = Gauntlet.today()
        lab = false
        siege = nil
        ball = nil
        gauntlet = daily ? GauntletRun(seed: Gauntlet.seed(for: day), daily: day) : GauntletRun()
        if board != nil && phase != .battle { prepareLevel(levelID) }
    }

    /// After a round is won: on to the next, tougher one.
    func nextGauntletRound() {
        guard gauntlet != nil, result?.won == true else { return }
        gauntlet?.advance()
        prepareLevel(levelID)
    }

    func playNext() { prepareLevel(nextMission) }

    /// The one after this, or this one while that's shut.
    var nextMission: Int {
        let next = min(levelID + 1, Campaign.levels.count)
        return progress.isOpen(Campaign.level(next)) ? next : levelID
    }

    func choose(level id: Int) {
        guard progress.isOpen(Campaign.level(id)) else { return }
        gauntlet = nil
        siege = nil
        ball = nil
        lab = false
        levelID = id
        if board != nil && phase != .battle { prepareLevel(id) }
    }

    /// The first mission, with its lesson again.
    func replayLesson() {
        progress.tutorialDone = false
        choose(level: 1)
    }

    // MARK: - The battle clock

    /// How fast the fight still runs once it's decided, until the results come up.
    static let decidedTempo: Float = 0.5

    func tickBattle(dt: Float, realDT: Float) {
        updateChallenge()
        if let left = countdown {
            countdownTimer -= realDT
            let shown = Int(countdownTimer.rounded(.up))
            if shown != left && shown > 0 {
                countdown = shown
                popup("\(shown)", at: SIMD3<Float>(0, 0.09, 0.02), style: .banner, tone: .white, life: 1)
                play(.countdown, at: .zero)
            }
            if countdownTimer <= 0 {
                countdown = nil
                if ball == nil {
                    popup("FIGHT!", at: SIMD3<Float>(0, 0.09, 0.02), style: .banner, tone: .gold, life: 1.2)
                } else {
                    // (Over the board it hid the players, who are on the field already.)
                    headline("KICK OFF!", tone: .gold, life: 1.2)
                }
                play(.horn, at: .zero)
                if let twist = gauntlet?.twist {
                    headline(twist.title, tone: twist.helps ? .lime : .magenta, detail: twist.text, life: 2.6)
                    play(twist.helps ? .whoosh : .alarm, at: .zero)
                }
            }
            for c in combatants { c.tickVisual(dt: dt) }
            moveSling(dt: dt)
            restBall(dt: dt)
            return
        }
        if let left = endTimer {
            endTimer = left - realDT
            updateCombat(dt: dt * Self.decidedTempo)
            // (Not with one of them in mid-air: that lands first. If you keep throwing them, it's had its second.)
            let flying = combatants.contains { $0.state == .airborne && Layout.inBounds($0.position) }
            if left - realDT <= (flying ? -1 : 0) { showResults() }
            return
        }
        if ball != nil {
            tickBall(dt: dt)
            return
        }
        // (Not while it's still teaching you.)
        if tutorialStep == nil { battleTime += dt }
        if lab {
            // The lab's clock never runs out.
            tickLive(dt: dt)
            return
        }
        if siege != nil {
            // Last Stand runs on waves, not the clock.
            tickSiege(dt: dt)
            if result == nil && endTimer == nil { tickLive(dt: dt) }
            return
        }
        let total = Tuning.battleLength + (overtime ? Tuning.overtimeLength : 0)
        let left = max(0, Int((total - battleTime).rounded(.up)))
        if left != secondsLeft {
            secondsLeft = left
            if left <= 10 && left > 0 && overtime { play(.countdown, at: .zero) }
        }
        if !overtime && battleTime >= Tuning.battleLength {
            if playerStars != enemyStars {
                finish(won: playerStars > enemyStars)
                return
            }
            overtime = true
            secondsLeft = Int(Tuning.overtimeLength)
            headline("OVERTIME", tone: .magenta, detail: "2× ENERGY", life: 2.2)
            play(.overtime, at: .zero)
        } else if overtime && battleTime >= Tuning.battleLength + Tuning.overtimeLength {
            decideOnTime()
            return
        }

        tickLive(dt: dt)
    }

    /// Everything that runs while the battle is live: energy, the AI, events, the room, hands, combat.
    private func tickLive(dt: Float) {
        let rate = (overtime ? 2 : 1) * energyBoost / Tuning.energyInterval
        if tutorialStep == nil || tutorialStep! > 0 {
            energy = min(Tuning.maxEnergy, energy + dt * rate)
        } else {
            energy = max(energy, 6)
        }
        let quarter = (Double(energy) * 4).rounded(.down) / 4
        if quarter != energyShown { energyShown = quarter }
        Profile.measure("ai") { ai.tick(dt: dt, overtime: overtime, game: self) }
        tickBoss()
        tickBosses(dt: dt)
        tickDrain(dt: dt)
        tickSupply(dt: dt)
        tickEvents(dt: dt)
        tickSkyway(dt: dt)
        Profile.measure("room") {
            tickBreach(dt: dt)
            tickNests(dt: dt)
            tickPods(dt: dt)
            tickCrawlers()
        }
        tickTutorial(dt: dt)
        Profile.measure("flicks") {
            trackHands(dt: dt)
            watchForSlam()
            fightCrawlers()
            carryCards(dt: dt)
            updateFlicks(dt: dt)
            updateSling(dt: dt)
        }
        Profile.measure("combat") { updateCombat(dt: dt) }
        Profile.measure("structureHP") { syncStructureHealth() }
    }

    func updateCombat(dt: Float) {
        Profile.measure("units") { updateCombatants(dt: dt) }
        Profile.measure("projectiles") { updateProjectiles(dt: dt) }
        Profile.measure("spells") {
            updateSpells(dt: dt)
            updateSaws(dt: dt)
            updateMagnets(dt: dt)
            moveSling(dt: dt)
            moveBall(dt: dt)
        }
        smoulder(dt: dt)
    }

    private func tickBoss() {
        guard let boss = level.boss, !bossSpawned, battleTime >= boss.at else { return }
        bossSpawned = true
        // It comes through your ceiling in a drop pod (GameController+DropPod).
        dropPod(at: bossSpot, boss: boss.who)
    }

    /// The bosses this fight can bring, to have their models ready.
    var bossesToCome: [Boss] {
        if lab { return Boss.allCases }
        if let run = siege { return run.rush ? Siege.warlords : (1...Siege.waves).compactMap(Siege.boss) }
        return level.boss.map { [$0.who] } ?? []
    }

    /// Puts a boss on the board.
    @discardableResult
    func spawnBoss(_ who: Boss, at spot: SIMD3<Float>) -> Combatant? {
        let boss = spawn(.titan, team: .enemy, at: spot, cardLevel: 1, toughness: level.toughness, art: who.artName).first
        if let boss {
            boss.boss = who
            boss.maxHP *= (1 + Float(gauntlet?.round ?? siege?.wave ?? level.id) * 0.04) * who.build.hp * (inRush ? Siege.rushHP : 1)
            boss.stats.damage *= who.build.damage * (inRush ? Siege.rushDamage : 1)
            boss.stats.speed *= who.build.speed
            boss.hp = boss.maxHP
            boss.stats.scale *= who.size
        }
        play(who.voice, at: spot)
        return boss
    }

    /// Whether the level's bonus goal is met, as of now (`won`: the battle is being won).
    func challengeMet(won: Bool) -> Bool {
        switch level.challenge {
        case .ringOuts(let n): return stats.ringOuts >= n
        case .strikes(let n): return stats.strikes >= n
        case .flawless: return won && enemyStars == 0
        case .fast(let s): return won && battleTime <= Float(s)
        case .thrifty(let n): return won && stats.deployed <= n
        }
    }

    /// Keeps the scoreboard's bonus line current; a goal met mid-battle gets a callout.
    func updateChallenge() {
        guard ball == nil else { return }
        if let run = siege {
            let line = "\(run.rush ? "WARLORD" : "WAVE") \(run.wave)/\(run.waves)"
            if line != challengeLine { challengeLine = line }
            if challengeState != nil { challengeState = nil }
            return
        }
        if let run = gauntlet {
            let line = "ROUND \(run.round)" + (run.twist.map { ", " + $0.title } ?? "")
            if line != challengeLine { challengeLine = line }
            if challengeState != nil { challengeState = nil }
            return
        }
        let line: String
        let state: Bool?
        switch level.challenge {
        case .ringOuts(let n):
            line = "OFF THE BOARD \(min(n, stats.ringOuts))/\(n)"
            state = stats.ringOuts >= n ? true : nil
        case .strikes(let n):
            line = "STRIKES \(min(n, stats.strikes))/\(n)"
            state = stats.strikes >= n ? true : nil
        case .flawless:
            line = "NO TOWER LOST"
            state = enemyStars > 0 ? false : nil
        case .fast(let s):
            let left = max(0, s - Int(battleTime))
            line = "WIN INSIDE \(left / 60):" + String(format: "%02d", left % 60)
            state = battleTime > Float(s) ? false : nil
        case .thrifty(let n):
            line = "CARDS \(stats.deployed)/\(n)"
            state = stats.deployed > n ? false : nil
        }
        if line != challengeLine { challengeLine = line }
        if state != challengeState {
            if state == true && phase == .battle {
                popup("BONUS DONE", at: SIMD3<Float>(0, 0.09, -0.05), style: .callout, tone: .gold, detail: level.challenge.text)
                play(.star, at: .zero)
            }
            challengeState = state
        }
    }

    func syncStructureHealth() {
        var values = structureHealth
        for c in combatants where c.isBaseBuilding {
            let index: Int
            switch c.role {
            case .tower(let lane): index = (c.team == .player ? 0 : 3) + (lane == 0 ? 0 : 2)
            case .core: index = c.team == .player ? 1 : 4
            default: continue
            }
            values[index] = c.isAlive ? Double(max(0, c.hp / c.maxHP)) : 0
        }
        if zip(values, structureHealth).contains(where: { abs($0 - $1) > 0.008 }) || values.contains(0) && values != structureHealth {
            structureHealth = values
            let left = BaseLeft(values)
            if left != baseLeft { baseLeft = left }
        }
        if let boss = combatants.first(where: { $0.isBoss && $0.isAlive }), let who = boss.boss {
            let share = Double(boss.hp / boss.maxHP)
            if bossUp?.who != who || abs(bossUp!.health - share) > 0.01 { bossUp = BossUp(who: who, health: share) }
        } else if bossUp != nil {
            bossUp = nil
        }
    }

    /// Time's up in overtime: more stars wins, then more health left in the base.
    private func decideOnTime() {
        if playerStars != enemyStars {
            finish(won: playerStars > enemyStars)
            return
        }
        func share(_ team: Team) -> Float {
            let mine = combatants.filter { $0.team == team && $0.isBaseBuilding }
            return mine.reduce(0) { $0 + max(0, $1.hp) / $1.maxHP }
        }
        finish(won: share(.player) > share(.enemy))
    }

    // MARK: - The end

    /// A base building fell. Stars, slow motion, and maybe the end.
    func structureDestroyed(_ c: Combatant) {
        // Its bar goes with it, even if it falls in the last beat of a fight.
        syncStructureHealth()
        let scorer = c.team.opponent
        let tone: Popup.Tone = scorer == .player ? .gold : .red
        let before = playerStars
        if c.role == .core {
            // The slingshot goes down with the core it stands on.
            if scorer == .enemy { clearSling() }
            if scorer == .player { playerStars = 3 } else { enemyStars = 3 }
            headline(scorer == .player ? "CORE DESTROYED" : "CORE LOST", tone: tone, life: 2.5)
            slowMo = (1.4, 0.2)
            finish(won: scorer == .player, byCore: true)
        } else {
            if scorer == .player { playerStars += 1 } else { enemyStars += 1 }
            headline(scorer == .player ? "TOWER DOWN" : "TOWER LOST", tone: tone, life: 2)
            slowMo = (0.5, 0.3)
            if scorer == .player, case .tower = c.role {
                // Their side of that lane opens up for your deploys.
                showZones()
            }
        }
        // Each star out of the fire and up to the scoreboard.
        for (k, place) in (before..<max(playerStars, before)).enumerated() {
            sendStar(place, from: c.position + SIMD3<Float>(0, 0.1, 0.01), after: 0.18 * Float(k))
        }
    }

    func isPushOpen(lane: Int) -> Bool {
        // Last Stand has no towers to take: your half is yours, the gate's is theirs.
        siege == nil && !combatants.contains { $0.team == .enemy && $0.role == .tower(lane: lane) && $0.isAlive }
    }

    /// Ends the battle; the results panel follows after a beat. `byCore`: one just blew up, which has a banner of its own. The fanfare
    /// waits for its last blast then, and ends on the first star.
    func finish(won: Bool, byCore: Bool = false) {
        guard endTimer == nil, result == nil else { return }
        cancelDrag()
        clearHands()
        clearTheAir()
        endTimer = 2.2
        if byCore {
            effects.later(Self.coreEnd) { [weak self] in self?.play(won ? .victory : .defeat, at: .zero) }
        } else {
            play(won ? .victory : .defeat, at: .zero)
            headline(won ? "VICTORY" : "DEFEAT", tone: won ? .gold : .red, detail: ball.map { "\($0.you) to \($0.them)" }, life: 2.6)
        }
        var outcome = BattleResult(won: won, stars: won ? max(1, playerStars) : 0, scrap: 0, unlocked: nil, newBest: false,
                                   flicks: stats.flicks, ringOuts: stats.ringOuts, shockKills: stats.shockKills)
        if let run = gauntlet {
            outcome.bestCombo = stats.bestCombo
            outcome.gauntletRound = run.round
            outcome.elites = stats.elites
            outcome.scrap = Int((Float((won ? Tuning.gauntletScrap(run.round) : 10 + 5 * run.round) + 10 * stats.elites) * difficulty.scrap).rounded())
            outcome.newBest = Gauntlet.cleared(run.round, won: won) > progress.gauntletBest
            pendingResult = outcome
            return
        }
        if let match = ball {
            outcome.bestCombo = 0
            outcome.ball = match
            outcome.ballNew = won && match.foe == progress.ballWins
            (outcome.shots, outcome.saves) = (stats.shots, stats.saves)
            outcome.stars = 0
            outcome.scrap = Int((Float(League.scrap(won: won, by: match.you - match.them, firstTime: outcome.ballNew, last: match.foe == League.teams.count - 1))
                                 * difficulty.scrap).rounded())
            pendingResult = outcome
            return
        }
        if let run = siege {
            let held = won ? run.waves : run.cleared
            outcome.bestCombo = stats.bestCombo
            outcome.siegeWaves = held
            outcome.stars = won ? max(1, playerStars) : 0
            if run.rush {
                let time = Int(battleTime.rounded(.up))
                outcome.rushTime = time
                outcome.scrap = Int((Float(Siege.rushScrap(beaten: held, medal: won ? Medal(time: time) : nil)) * difficulty.scrap).rounded())
                // The clock's what counts, once you've beaten them all.
                outcome.newBest = won ? progress.rushBest == 0 || time < progress.rushBest : progress.rushBest == 0 && held > run.best
            } else {
                outcome.scrap = Int((Float(Siege.scrap(cleared: held, won: won)) * difficulty.scrap).rounded())
                outcome.newBest = held > run.best
            }
            pendingResult = outcome
            return
        }
        outcome.scrap = Int((Float(won ? 60 + 30 * outcome.stars : 15 + 10 * playerStars) * difficulty.scrap).rounded())
        outcome.bestCombo = stats.bestCombo
        updateChallenge()
        if won && challengeMet(won: true) {
            outcome.challengeMet = true
            if !progress.challenges.contains(levelID) {
                outcome.challengeNew = true
                outcome.scrap += Challenge.reward
            }
        }
        if won {
            let previous = progress.stars[levelID] ?? 0
            if previous == 0, let card = level.unlocks, !progress.unlocked.contains(card) {
                outcome.unlocked = card
                outcome.scrap += 100
            }
            outcome.newBest = outcome.stars > previous
            outcome.gauntletOpened = previous == 0 && levelID == Gauntlet.unlockLevel
            outcome.ballOpened = previous == 0 && levelID == League.unlockLevel
            outcome.rushOpened = previous == 0 && levelID == Siege.rushUnlock
        }
        if let card = outcome.unlocked {
            // You see it before the panel has it.
            endTimer! += Tuning.prizeStay
            bringPrize(card, after: byCore ? Self.coreEnd + Tuning.prizeWait : 1)
        }
        pendingResult = outcome
    }

    /// Puts what the fight was worth in your save. Just before the results come up, or when you leave without waiting for them.
    @discardableResult
    func bankResult() -> BattleResult? {
        guard var outcome = pendingResult else { return nil }
        pendingResult = nil
        // The lab saves nothing.
        if !lab {
            var p = progress
            if let round = outcome.gauntletRound {
                if !outcome.won { gauntlet?.over = true }
                let cleared = Gauntlet.cleared(round, won: outcome.won)
                p.gauntletBest = max(p.gauntletBest, cleared)
                if let day = gauntlet?.daily {
                    p.dailyBest = max(p.dailyBest(on: day), cleared)
                    p.dailyDay = day
                }
            } else if let match = outcome.ball {
                if outcome.won { p.ballWins = max(p.ballWins, match.foe + 1) }
                p.counters[Lifetime.hatTricks.rawValue, default: 0] += match.yours >= 3 ? 1 : 0
            } else if let held = outcome.siegeWaves, let time = outcome.rushTime {
                p.rushBeaten = max(p.rushBeaten, held)
                if outcome.won { p.rushBest = p.rushBest == 0 ? time : min(p.rushBest, time) }
            } else if let held = outcome.siegeWaves {
                p.siegeBest = max(p.siegeBest, held)
            } else if outcome.won {
                p.stars[levelID] = max(p.stars[levelID] ?? 0, outcome.stars)
                if let card = outcome.unlocked { p.win(card) }
                if outcome.challengeNew, !p.challenges.contains(levelID) { p.challenges.append(levelID) }
            }
            p.scrap += outcome.scrap
            if level.tutorial { p.tutorialDone = true }
            let added: [(Lifetime, Int)] = [(.ringOuts, stats.ringOuts), (.strikes, stats.strikes), (.bombTosses, stats.bombTosses),
                                            (.hacks, stats.hacks), (.elites, stats.elites), (.supplies, stats.supplies),
                                            (.wins, outcome.won ? 1 : 0), (.interrupts, stats.interrupts), (.pitDrops, stats.pitDrops),
                                            (.shockKills, stats.shockKills), (.crawlers, stats.crawlers), (.bonks, stats.bonks),
                                            (.piled, stats.piled), (.saves, stats.saves)]
            for (stat, n) in added { p.counters[stat.rawValue, default: 0] += n }
            p.counters[Lifetime.bestCombo.rawValue] = max(p.counters[Lifetime.bestCombo.rawValue] ?? 0, stats.bestCombo)
            outcome.feats = p.claimFeats()
            // Paid into the save by claimFeats; shown in the results' scrap too.
            outcome.scrap += outcome.feats.reduce(0) { $0 + $1.reward }
            progress = p
            if GameController.persistsProgress { p.save() }
        }
        return outcome
    }

    /// The fight you're leaving was the last boss's, you've won it, and you haven't seen the closing film.
    var endsTheGame: Bool {
        guard let over = pendingResult ?? result, over.won, over.gauntletRound == nil, over.siegeWaves == nil, over.ball == nil else { return false }
        return !lab && levelID == Campaign.levels.count && !progress.endingSeen
    }

    func sawEnding() {
        progress.endingSeen = true
        if GameController.persistsProgress { progress.save() }
    }

    private func showResults() {
        endTimer = nil
        guard let outcome = bankResult() else { return }
        result = outcome
        phase = .results
        clearStars()
        for p in popups where p.style == .headline { removePopup(p.id) }
        settleBoard()
        for c in combatants where c.role == .unit && c.isAlive {
            c.state = .stunned
            c.stun = 1000
            c.cheers = c.team == .player ? outcome.won : !outcome.won
        }
        for slot in cards { slot?.root.isEnabled = false }
        nextCardEntity?.isEnabled = false
        handles?.isEnabled = true
        layoutPanels()
        if outcome.gauntletRound == nil && outcome.siegeWaves == nil && outcome.ball == nil && outcome.won { showTrophy(stars: outcome.stars) }
        if outcome.won { gatherRound() }
        Task { await Slab.fetch(nextArena) }
    }

    /// Nothing hangs in the air behind the results: a robot in mid-flick comes down where it is, and one
    /// on its way off the board is gone, like any shockbot still flying.
    private func settleBoard() {
        for c in combatants where c.state == .airborne || c.state == .falling {
            if c.state == .airborne && Layout.inBounds(c.position) {
                c.position.y = 0
                c.visual.orientation = Combatant.upright
                c.visual.position = .zero
            } else {
                c.state = .dead
                c.entity.removeFromParent()
            }
        }
        for bot in sling?.bots ?? [] where bot.place == .air { bot.move(to: .gone) }
    }

    // MARK: - Upgrades

    func upgradeCost(_ card: CardKind) -> Int? {
        let level = progress.level(of: card)
        guard level < Tuning.maxCardLevel else { return nil }
        return Tuning.upgradeCost(toLevel: level + 1)
    }

    /// Cards in your deck you have the scrap to upgrade right now.
    var upgradesReady: [CardKind] {
        progress.activeDeck.filter { card in upgradeCost(card).map { progress.scrap >= $0 } ?? false }
    }

    /// A card in your deck one affordable upgrade short of its mod.
    var modReady: CardKind? {
        upgradesReady.first { progress.level(of: $0) == CardKind.modLevel - 1 }
    }

    /// The one to spend your scrap on next: one that brings a mod, or else the one that's furthest behind.
    var nextUpgrade: CardKind? {
        modReady ?? upgradesReady.min { progress.level(of: $0) < progress.level(of: $1) }
    }

    func upgrade(_ card: CardKind) {
        guard let cost = upgradeCost(card), progress.scrap >= cost, progress.unlocked.contains(card) else { return }
        var p = progress
        p.scrap -= cost
        p.cardLevels[card] = p.level(of: card) + 1
        progress = p
        if GameController.persistsProgress { p.save() }
        // The sound is the deck screen's (UISounds): the board may not exist between fights.
        if p.level(of: card) == CardKind.modLevel { modUnlocked = card }
    }

    func toggleDeck(_ card: CardKind) {
        guard progress.unlocked.contains(card) else { return }
        var p = progress
        var deck = p.activeDeck
        if let i = deck.firstIndex(of: card) {
            guard deck.count > 5 else { return }
            deck.remove(at: i)
        } else {
            guard deck.count < 8 else { return }
            deck.append(card)
        }
        p.deck = deck
        progress = p
        if GameController.persistsProgress { p.save() }
    }

    /// Puts `new` in your deck in `old`'s place.
    func swapDeck(_ old: CardKind, for new: CardKind) {
        var p = progress
        p.deck = p.activeDeck
        guard p.unlocked.contains(new), !p.deck.contains(new), let i = p.deck.firstIndex(of: old) else { return }
        p.deck[i] = new
        progress = p
        if GameController.persistsProgress { p.save() }
    }

    /// You've been to the deck: nothing in it is new any more.
    func sawNewCards() {
        guard !progress.fresh.isEmpty else { return }
        progress.fresh = []
        if GameController.persistsProgress { progress.save() }
    }

    func resetProgress() {
        progress = Progress()
        if GameController.persistsProgress { progress.save() }
        levelID = 1
    }
}
