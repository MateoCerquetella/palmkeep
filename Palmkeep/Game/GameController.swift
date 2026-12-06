import Foundation
import SwiftUI
import RealityKit
import UIKit
import simd

/// Runs the whole game: placement, training, build phases, waves and the end screens.
/// Driven once per frame by `update(dt:)` from the RealityView.
@MainActor
@Observable
final class GameController {
    // MARK: - State the HUD reads

    var phase: GamePhase = .placing
    var embers = Tuning.startingEmbers
    var keepHP = Tuning.keepHP
    var keepMaxHP = Tuning.keepHP
    var wave = 0
    var enemiesLeft = 0
    var tutorialStep = 0
    var selectedItem: ShopItem?
    var slamCharge: Float = 1
    var wardCharge: Float = 1
    var toast: String?
    var bestChain = 0
    /// 0...1 while a Warlord is on the board, for the HUD.
    var bossHealth: Double?
    var totalKills = 0
    /// After beating wave 5 the player can keep going; waves scale forever.
    var endless = false

    /// Frozen: no spawns, no AI, thrown raiders held in mid-air.
    var paused = false

    /// Persisted personal bests, shown in the launcher window.
    var recordWave = UserDefaults.standard.integer(forKey: Prefs.recordWave)
    var recordChain = UserDefaults.standard.integer(forKey: Prefs.recordChain)
    /// Feats earned in any run, and the one to celebrate in the HUD right now.
    var feats = Feat.load()
    var latestFeat: Feat?
    /// Stars for the run just won (1 to 3, by how much of the keep is left), and the best per difficulty.
    var runStars = 0
    var bestStars: [Difficulty: Int] = Dictionary(uniqueKeysWithValues: Difficulty.allCases.map {
        ($0, UserDefaults.standard.integer(forKey: Prefs.bestStars($0)))
    })
    @ObservationIgnored var latestFeatTimer: Float = 0
    @ObservationIgnored var pendingFeats: [Feat] = []
    /// Off for the DEBUG demo autopilot, so staged runs don't save records or feats.
    static var persistsProgress = true
    /// Cleared at the start of each wave; set when a raider lands a blow on the keep.
    @ObservationIgnored var keepHitThisWave = false
    /// The newest chain label, so kills in the same instant update it instead of stacking.
    @ObservationIgnored var chainLabel: (entity: Entity, time: Double, reward: Int)?
    #if DEBUG
    @ObservationIgnored var photoFreeze = false
    #endif

    // MARK: - Settings (persisted)

    /// Gesture thresholds and HUD height, adjustable in the launcher.
    var feel = HandFeel.load() {
        didSet { if feel != oldValue { feel.save() } }
    }

    /// Picked in the launcher; applied when the next run starts (see `runDifficulty`).
    var difficulty = Difficulty(rawValue: UserDefaults.standard.string(forKey: Prefs.difficulty) ?? "") ?? .normal {
        didSet { UserDefaults.standard.set(difficulty.rawValue, forKey: Prefs.difficulty) }
    }
    private(set) var runDifficulty = Difficulty.normal
    var soundEffectsOn = Prefs.bool(Prefs.soundEffects, default: true) {
        didSet {
            UserDefaults.standard.set(soundEffectsOn, forKey: Prefs.soundEffects)
            sounds.effectsOn = soundEffectsOn
        }
    }
    /// The board's size, set with the two-handed grip or the launcher slider; kept for next time.
    var boardSize: Float = UserDefaults.standard.object(forKey: Prefs.boardSize) as? Float ?? 1 {
        didSet { UserDefaults.standard.set(boardSize, forKey: Prefs.boardSize) }
    }
    var handGlowOn = Prefs.bool(Prefs.handGlow, default: true) {
        didSet { UserDefaults.standard.set(handGlowOn, forKey: Prefs.handGlow) }
    }
    var musicOn = Prefs.bool(Prefs.music, default: true) {
        didSet {
            UserDefaults.standard.set(musicOn, forKey: Prefs.music)
            sounds.musicOn = musicOn
        }
    }

    // MARK: - Scene

    let tracking: TrackingService
    let root: Entity
    let effects: Effects
    let sounds: SoundBank
    @ObservationIgnored var reachMarker: Entity?
    @ObservationIgnored var longbow = Longbow()
    @ObservationIgnored var gauntlet = Gauntlet()
    @ObservationIgnored var market = Market()
    @ObservationIgnored var touch = TableTouch()
    @ObservationIgnored var command = Command()
    @ObservationIgnored var claws = Claws()
    @ObservationIgnored var coreRaise: CoreRaise?
    @ObservationIgnored var grip = BoardGrip()
    @ObservationIgnored var unitShadows: [Entity.ID: Entity] = [:]
    @ObservationIgnored var glow = HandGlow()
    /// End screen: how far a thumbs up (positive) or thumbs down (negative) has been held, -1...1.
    var thumbsProgress: Double = 0
    /// Defenses still growing up out of the table: entity, age, full scale.
    @ObservationIgnored var rising: [(entity: Entity, age: Float, base: SIMD3<Float>)] = []
    @ObservationIgnored var slamMarker: Entity?
    @ObservationIgnored var keepCrumble: Float = 0
    /// The keep's flag, when the authored model is loaded.
    @ObservationIgnored var keepRig: Rig?
    @ObservationIgnored var tutorialHint: (root: Entity, arrow: Entity, ring: Entity)?
    @ObservationIgnored var hud: Entity? { didSet { attachHUD() } }
    /// Where the player dragged the panel, relative to its spot behind the board (board space).
    @ObservationIgnored var hudOffset = SIMD3<Float>.zero
    @ObservationIgnored var hudMoved = false
    @ObservationIgnored var hudHandle: Entity?
    @ObservationIgnored var hudDrag: (offset: SIMD3<Float>, point: SIMD3<Float>)?
    @ObservationIgnored var board: Entity?
    @ObservationIgnored var keep: Entity?
    /// Rubble that replaces the keep after a defeat, and the raiders dancing on it.
    @ObservationIgnored var ruins: Entity?
    /// The "a Digger is tunnelling" hint shows once per run.
    @ObservationIgnored var diggerWarned = false
    @ObservationIgnored var celebrants: [(root: Entity, visual: Entity, rig: Rig?, phase: Float)] = []
    @ObservationIgnored var wardRing: Entity?
    @ObservationIgnored var wardFill: Entity?
    @ObservationIgnored var tableHighlights: [UUID: Entity] = [:]
    @ObservationIgnored var subscriptions: [EventSubscription] = []

    // MARK: - Simulation

    @ObservationIgnored var enemies: [Entity.ID: Enemy] = [:]
    @ObservationIgnored var walls: [Wall] = []
    @ObservationIgnored var brambles: [Bramble] = []
    @ObservationIgnored var towers: [Tower] = []
    @ObservationIgnored var wardens: [Warden] = []
    @ObservationIgnored var arrows: [Arrow] = []
    @ObservationIgnored var hands: [HandRuntime] = [HandRuntime(), HandRuntime()]
    @ObservationIgnored var clock: Double = 0
    @ObservationIgnored var spawnQueue: [SpawnEvent] = []
    @ObservationIgnored var waveClock: Float = 0
    @ObservationIgnored var slamCooldown: Float = 0
    @ObservationIgnored var wardCooldown: Float = 0
    @ObservationIgnored var wardHold: Float = 0
    @ObservationIgnored var wardGrace: Float = 0
    @ObservationIgnored var wardCenter = SIMD3<Float>.zero
    @ObservationIgnored var wardRadius: Float = 0.06
    @ObservationIgnored var chain = 0
    @ObservationIgnored var lastKillTime: Double = -10
    @ObservationIgnored var toastTimer: Float = 0
    @ObservationIgnored var keepShake: Float = 0

    init(tracking: TrackingService) {
        self.tracking = tracking
        self.root = Entity()
        self.effects = Effects()
        self.sounds = SoundBank()
        root.name = "Palmkeep"
        sounds.effectsOn = soundEffectsOn
        sounds.musicOn = musicOn
        startRun()
    }

    /// Fresh run state, using the difficulty picked in the launcher.
    private func startRun() {
        runDifficulty = difficulty
        keepMaxHP = runDifficulty.keepHP
        keepHP = keepMaxHP
        embers = runDifficulty.startingEmbers
        wave = 0
        enemiesLeft = 0
        bestChain = 0
        totalKills = 0
        endless = false
        paused = false
        bossHealth = nil
        diggerWarned = false
    }

    func resetRecords() {
        recordWave = 0
        recordChain = 0
        for difficulty in Difficulty.allCases {
            bestStars[difficulty] = 0
            UserDefaults.standard.removeObject(forKey: Prefs.bestStars(difficulty))
        }
        UserDefaults.standard.removeObject(forKey: Prefs.recordWave)
        UserDefaults.standard.removeObject(forKey: Prefs.recordChain)
        feats = []
        pendingFeats = []
        latestFeat = nil
        Feat.save(feats)
    }

    // MARK: - Pause

    var canPause: Bool { phase == .wave || phase == .tutorial }

    func pause() {
        guard canPause, !paused else { return }
        paused = true
        for i in hands.indices { release(hand: i) }
        // RealityKit keeps simulating dynamic bodies, so hold thrown raiders where they are.
        for enemy in enemies.values where enemy.state == .airborne {
            let motion = enemy.entity.components[PhysicsMotionComponent.self]
            enemy.heldMotion = (motion?.linearVelocity ?? .zero, motion?.angularVelocity ?? .zero)
            setKinematic(enemy.entity)
        }
        setPuppetsPaused(true)
        reachMarker?.isEnabled = false
        slamMarker?.isEnabled = false
        wardRing?.isEnabled = false
        wardFill?.isEnabled = false
        wardHold = 0
    }

    #if DEBUG
    /// Demo screenshots: stops the world like a pause, but the HUD keeps showing the action.
    func photo(freeze: Bool) {
        guard freeze != photoFreeze else { return }
        photoFreeze = freeze
        for enemy in enemies.values where enemy.state == .airborne {
            if freeze {
                let motion = enemy.entity.components[PhysicsMotionComponent.self]
                enemy.heldMotion = (motion?.linearVelocity ?? .zero, motion?.angularVelocity ?? .zero)
                setKinematic(enemy.entity)
            } else if let held = enemy.heldMotion {
                setDynamic(enemy.entity, velocity: held.linear, spin: held.angular)
                enemy.heldMotion = nil
            }
        }
    }
    #endif

    /// Skinned characters animate on their own clock, so they need telling when the game stops.
    func setPuppetsPaused(_ pause: Bool) {
        for enemy in enemies.values { enemy.puppet?.setPaused(pause) }
        for warden in wardens { warden.puppet?.setPaused(pause) }
        for tower in towers { tower.puppet?.setPaused(pause) }
    }

    func resume() {
        guard paused else { return }
        paused = false
        setPuppetsPaused(false)
        for enemy in enemies.values {
            if let held = enemy.heldMotion, enemy.state == .airborne {
                setDynamic(enemy.entity, velocity: held.linear, spin: held.angular)
            }
            enemy.heldMotion = nil
        }
    }

    /// Plays a spatial sound at a board-local position.
    func play(_ sound: Sound, at local: SIMD3<Float> = Arena.keepCenter) {
        sounds.play(sound, at: local, in: board)
    }

    var waveTitle: String {
        if wave == 0 { return "Before the storm" }
        return endless ? "Endless wave \(wave)" : "Wave \(wave) of \(Arena.totalWaves)"
    }

    var combatEnabled: Bool { phase == .wave || phase == .tutorial }

    private var musicForPhase: SoundBank.Music? {
        switch phase {
        case .placing, .defeat: return nil
        case .wave: return .battle
        case .tutorial, .building, .victory: return .calm
        }
    }

    var tutorialText: String {
        switch tutorialStep {
        case 0: return "Pinch the little raider between your thumb and index finger, lift it, and fling it."
        case 1: return "Make a fist and slam it down on the board."
        default: return "Touch your thumbs together and your index fingers together to make a triangle over the three raiders. Hold it until the circle fills."
        }
    }

    // MARK: - Frame loop

    func update(dt rawDT: Float) {
        let dt = min(max(rawDT, 0), 1.0 / 30.0)
        clock += Double(dt)
        tickToast(dt: dt)
        tickFeatToast(dt: dt)
        sounds.update(dt: dt)
        sounds.music(musicForPhase, in: root)
        layoutHUD()
        if paused { return }
        #if DEBUG
        if photoFreeze { return }
        #endif

        updateHandGlow()
        if phase == .placing {
            syncTableHighlights()
            updateTouchPlacement(dt: dt)
            return
        }
        guard board != nil else { return }

        updateBoardGrip()
        updateHands(dt: dt)
        updateBow(dt: dt)
        updateGauntlet(dt: dt)
        updateMarket(dt: dt)
        updateCommand(dt: dt)
        updateClaws(dt: dt)
        updateCoreRaise(dt: dt)
        if phase == .wave { tickSpawns(dt: dt) }
        updateEnemies(dt: dt)
        syncShadows()
        updateTutorialHint()
        updateDefenses(dt: dt)
        updateArrows(dt: dt)
        effects.update(dt: dt)
        keepRig?.pose("Flag", y: sin(Float(clock) * 2.3) * 0.35 + sin(Float(clock) * 5.1) * 0.08)
        tickCooldowns(dt: dt)
        tickKeepShake(dt: dt)
        tickKeepCrumble(dt: dt)
        tickRuins(dt: dt)
        if phase == .wave { checkWaveEnd() }
    }

    /// On defeat the keep sinks into the table in a cloud of dust.
    private func tickKeepCrumble(dt: Float) {
        guard keepCrumble > 0, let keep else { return }
        keepCrumble = max(0, keepCrumble - dt)
        let k = 1 - keepCrumble / 1.6
        keep.position = Arena.keepCenter + SIMD3<Float>(Float.random(in: -1...1) * 0.002, -0.12 * k * k, 0)
        keep.orientation = simd_quatf(angle: 0.25 * k, axis: SIMD3<Float>(1, 0, 0.3))
        if Float.random(in: 0...1) < 0.3 {
            effects.puff(at: Arena.keepCenter + SIMD3<Float>(Float.random(in: -0.05...0.05), 0.01, Float.random(in: -0.05...0.05)),
                         color: Models.stone, count: 2, size: 0.004)
        }
        if keepCrumble == 0 {
            keep.isEnabled = false
            raiseRuins()
        }
    }

    /// The defeat tableau: rubble where the keep stood, smoke, and a ring of gnawlings cheering.
    private func raiseRuins() {
        guard let ruins, let board else { return }
        ruins.isEnabled = true
        ruins.scale = SIMD3<Float>(1, 0.2, 1)
        effects.puff(at: Arena.keepCenter + SIMD3<Float>(0, 0.02, 0), color: Models.stone, count: 14, size: 0.005)
        play(.smash, at: Arena.keepCenter)
        for i in 0..<5 {
            let angle = Float(i) / 5 * 2 * .pi + 0.4
            let made = Models.creature(.gnawling)
            made.root.name = "celebrant"
            made.root.components.remove(PhysicsBodyComponent.self)
            made.root.components.remove(CollisionComponent.self)
            let spot = Arena.keepCenter + SIMD3<Float>(cos(angle) * 0.095, 0, sin(angle) * 0.095)
            made.root.position = spot
            // Face the rubble.
            let toward = Arena.keepCenter - spot
            made.root.orientation = simd_quatf(angle: atan2(toward.x, toward.z), axis: SIMD3<Float>(0, 1, 0))
            board.addChild(made.root)
            made.puppet?.loop(.cheer, speed: 0.85 + Float(i) * 0.07)
            celebrants.append((made.root, made.visual, made.rig, Float(i) * 1.7))
        }
    }

    private func tickRuins(dt: Float) {
        guard let ruins, ruins.isEnabled else { return }
        if ruins.scale.y < 1 { ruins.scale.y = min(1, ruins.scale.y + dt * 4) }
        if Float.random(in: 0...1) < dt * 3 {
            effects.smoke(at: Arena.keepCenter + SIMD3<Float>(Float.random(in: -0.03...0.03), 0.03, Float.random(in: -0.03...0.03)))
        }
        let t = Float(clock)
        for c in celebrants where c.rig != nil {
            // Hop with arms up, out of step with each other.
            let hop = abs(sin(t * 7 + c.phase))
            c.visual.position.y = hop * 0.012
            let wave = sin(t * 9 + c.phase)
            c.rig?.pose("Arm_L", x: -2.6 + wave * 0.35)
            c.rig?.pose("Arm_R", x: -2.6 - wave * 0.35)
            c.rig?.pose("Leg_L", x: -0.3 * hop)
            c.rig?.pose("Leg_R", x: 0.3 * hop)
            c.rig?.pose("Head", x: -0.3)
            c.rig?.pose("Ear_L", x: sin(t * 11 + c.phase) * 0.4)
            c.rig?.pose("Ear_R", x: -sin(t * 11 + c.phase) * 0.4)
        }
    }

    private func restoreKeep() {
        keepCrumble = 0
        ruins?.isEnabled = false
        celebrants.forEach { $0.root.removeFromParent() }
        celebrants.removeAll()
        keep?.isEnabled = true
        keep?.position = Arena.keepCenter
        keep?.orientation = simd_quatf(angle: 0, axis: SIMD3<Float>(0, 1, 0))
    }

    /// A won campaign earns one star, two with half the keep standing, three with 85% of it.
    static func stars(keepLeft share: Float) -> Int {
        share >= Tuning.threeStarKeep ? 3 : share >= Tuning.twoStarKeep ? 2 : 1
    }

    private func recordStars() {
        guard GameController.persistsProgress, runStars > (bestStars[runDifficulty] ?? 0) else { return }
        bestStars[runDifficulty] = runStars
        UserDefaults.standard.set(runStars, forKey: Prefs.bestStars(runDifficulty))
    }

    private func recordRun() {
        // Only finished waves count: on defeat, or when a run is abandoned mid-wave.
        let reached = phase == .defeat || phase == .wave ? wave - 1 : wave
        guard GameController.persistsProgress else { return }
        if reached > recordWave {
            recordWave = reached
            UserDefaults.standard.set(reached, forKey: Prefs.recordWave)
        }
        if bestChain > recordChain {
            recordChain = bestChain
            UserDefaults.standard.set(bestChain, forKey: Prefs.recordChain)
        }
    }

    private func tickCooldowns(dt: Float) {
        slamCooldown = max(0, slamCooldown - dt)
        wardCooldown = max(0, wardCooldown - dt)
        let slam = 1 - slamCooldown / Tuning.slamCooldown
        let ward = 1 - wardCooldown / Tuning.wardCooldown
        // Only push to SwiftUI when the value moves visibly.
        if abs(slam - slamCharge) > 0.04 || (slam >= 1 && slamCharge < 1) { slamCharge = slam }
        if abs(ward - wardCharge) > 0.04 || (ward >= 1 && wardCharge < 1) { wardCharge = ward }
    }

    private func tickKeepShake(dt: Float) {
        guard keepShake > 0, let keep else { return }
        keepShake = max(0, keepShake - dt)
        if keepShake > 0 {
            keep.position = Arena.keepCenter + SIMD3<Float>(Float.random(in: -1...1), 0, Float.random(in: -1...1)) * 0.0015
        } else {
            keep.position = Arena.keepCenter
        }
    }

    private func tickToast(dt: Float) {
        guard toast != nil else { return }
        toastTimer -= dt
        if toastTimer <= 0 { toast = nil }
    }

    func say(_ text: String, for seconds: Float = 3) {
        toast = text
        toastTimer = seconds
    }

    /// Short complaint: a toast plus a buzz.
    func refuse(_ text: String) {
        say(text)
        play(.nope)
    }

    /// Big floating title in front of the keep's towers. Low and forward enough that, from a seated
    /// player's eyes, it never drifts into the HUD panel standing behind the board.
    func banner(_ text: String, color: UIColor? = nil) {
        effects.title(text, at: Arena.keepCenter + SIMD3<Float>(0, 0.16, 0.06), color: color ?? Models.gold)
    }

    // MARK: - Placement

    private func syncTableHighlights() {
        let tables = tracking.tables
        for (id, entity) in tableHighlights where tables[id] == nil {
            entity.removeFromParent()
            tableHighlights[id] = nil
        }
        for (id, table) in tables {
            let pad: Entity
            if let existing = tableHighlights[id] {
                pad = existing
            } else {
                pad = Models.tableHighlight()
                root.addChild(pad)
                tableHighlights[id] = pad
            }
            pad.position = table.center + SIMD3<Float>(0, 0.003, 0)
            pad.orientation = yawRotation(table.yaw)
            pad.scale = SIMD3<Float>(table.width, 1, table.depth)
        }
    }

    private func clearHighlights() {
        tableHighlights.values.forEach { $0.removeFromParent() }
        tableHighlights.removeAll()
    }

    /// Where "Place it in front of me" puts the board when there is no head pose (the simulator).
    static var fallbackBoardPoint = SIMD3<Float>(0, 0.8, -0.6)

    func placeInFront() {
        guard phase == .placing else { return }
        var point = GameController.fallbackBoardPoint
        if let head = tracking.devicePose() {
            let position = head.translation
            var forward = -SIMD3<Float>(head.columns.2.x, 0, head.columns.2.z)
            if simd_length(forward) < 0.01 { forward = SIMD3<Float>(0, 0, -1) }
            forward = simd_normalize(forward)
            point = position + forward * 0.6
            point.y = position.y - 0.5
        }
        placeBoard(at: point)
    }

    /// `yaw` nil: the board's front turns toward you.
    /// The yaw that turns a board at `point` to face you.
    func yawToward(head point: SIMD3<Float>) -> Float {
        guard let head = tracking.devicePose() else { return 0 }
        let toHead = head.translation - point
        return abs(toHead.x) + abs(toHead.z) > 0.01 ? atan2(toHead.x, toHead.z) : 0
    }

    /// `raiseByHand`: the core starts flat and you lift it up yourself (the desk-corner setup).
    func placeBoard(at point: SIMD3<Float>, yaw fixedYaw: Float? = nil, raiseByHand: Bool = false) {
        clearHighlights()
        let newBoard = Models.board()
        let yaw = fixedYaw ?? yawToward(head: point)
        newBoard.position = point
        newBoard.orientation = yawRotation(yaw)
        newBoard.scale = SIMD3<Float>(repeating: boardSize)
        grip = BoardGrip()
        grip.yaw = yaw
        unitShadows = [:]
        root.addChild(newBoard)
        board = newBoard

        let newKeep = Models.keep()
        newKeep.position = Arena.keepCenter
        newBoard.addChild(newKeep)
        newBoard.addChild(Models.contactShadow(radius: 0.085))
        keep = newKeep
        keepRig = Rig(newKeep, joints: ["Flag"])
        let newRuins = Models.ruins()
        newRuins.position = Arena.keepCenter
        newRuins.isEnabled = false
        newBoard.addChild(newRuins)
        ruins = newRuins

        let ring = Models.wardRing()
        let fill = Models.wardDisc(opacity: 0.55)
        ring.isEnabled = false
        fill.isEnabled = false
        newBoard.addChild(ring)
        newBoard.addChild(fill)
        wardRing = ring
        wardFill = fill

        let reach = Models.marker(color: Models.gold, opacity: 0.6)
        let slamZone = Models.marker(color: Models.roof, opacity: 0.3)
        newBoard.addChild(reach)
        newBoard.addChild(slamZone)
        reachMarker = reach
        slamMarker = slamZone

        newBoard.addChild(effects.root)
        attachHUD()
        keepPanelSize()
        startTutorial(raiseByHand: raiseByHand)
    }

    func attachHUD() {
        guard let hud else { return }
        guard let board else {
            hud.removeFromParent()
            hudHandle?.removeFromParent()
            return
        }
        if hud.parent !== board {
            hud.removeFromParent()
            board.addChild(hud)
        }
        hud.position = SIMD3<Float>(0, 0.25, -Arena.halfDepth - 0.04) + hudOffset
        if hudHandle == nil {
            // Looks and works like a window's grab bar: look at it (or reach for it) and drag.
            let handle = Entity()
            handle.name = "hudHandle"
            Models.add(handle, Models.box(0.07, 0.0065, 0.002), Models.glow(.white, opacity: 0.75), at: .zero)
            handle.components.set(CollisionComponent(shapes: [.generateBox(size: SIMD3<Float>(0.14, 0.04, 0.02))]))
            handle.components.set(InputTargetComponent())
            handle.components.set(HoverEffectComponent())
            hudHandle = handle
        }
        if let handle = hudHandle, handle.parent !== board { board.addChild(handle) }
        layoutHUD()
    }

    /// The HUD floats behind the board with its lower edge above the keep's silhouette, so the
    /// castle never hides the shop. The panel grows and shrinks with the phase, so this follows
    /// its height every frame. Once you've dragged it somewhere, it also turns to face you.
    func layoutHUD() {
        guard let hud, hud.parent != nil else { return }
        let height = hud.visualBounds(relativeTo: hud).extents.y
        guard height > 0.01 else { return }
        let y = feel.hudFloor + height / 2 + hudOffset.y
        if abs(hud.position.y - y) > 0.002 { hud.position.y = y }
        if hudMoved, let board, let head = tracking.devicePose() {
            let local = board.convert(position: head.translation, from: nil)
            let to = local - hud.position
            if abs(to.x) + abs(to.z) > 0.05 { hud.orientation = yawRotation(atan2(to.x, to.z)) }
        }
        if let handle = hudHandle {
            handle.position = hud.position - SIMD3<Float>(0, height / 2 + 0.02, 0)
            handle.orientation = hud.orientation
        }
    }

    /// Dragging the grab bar under the panel moves it (in board space, so it stays with the board).
    func dragHUD(entity: Entity, to world: SIMD3<Float>) {
        guard let handle = hudHandle, let board, isEntity(entity, inside: handle) else { return }
        let local = board.convert(position: world, from: nil)
        if hudDrag == nil { hudDrag = (hudOffset, local) }
        guard let start = hudDrag else { return }
        var offset = start.offset + (local - start.point)
        offset = offset.clamped(lowerBound: SIMD3<Float>(-1.2, -0.3, -1.0), upperBound: SIMD3<Float>(1.2, 1.0, 1.0))
        hudOffset = offset
        hudMoved = true
        hud?.position.x = offset.x
        hud?.position.z = -Arena.halfDepth - 0.04 + offset.z
        layoutHUD()
    }

    func endHUDDrag() { hudDrag = nil }

    /// Wipes the board so the player can pick a new spot.
    func resetToPlacement() {
        // Leaving or moving the board mid-run still keeps your best wave and chain.
        if wave > 0 || bestChain > 0 { recordRun() }
        clearBattlefield()
        effects.root.removeFromParent()
        board?.removeFromParent()
        board = nil
        longbow = Longbow()
        let weapon = gauntlet.weapon
        gauntlet = Gauntlet()
        gauntlet.weapon = weapon
        market = Market()
        command = Command()
        claws.blades.flatMap { $0 }.forEach { $0.removeFromParent() }
        claws = Claws()
        coreRaise?.handle?.removeFromParent()
        coreRaise = nil
        grip = BoardGrip()
        touch.cornerMark?.removeFromParent()
        touch.cornerMark = nil
        touch.firstCorner = nil
        unitShadows = [:]
        hudOffset = .zero
        hudMoved = false
        hudDrag = nil
        keep = nil
        wardRing = nil
        wardFill = nil
        reachMarker = nil
        slamMarker = nil
        sounds.stopAll()
        tutorialHint = nil
        hud?.removeFromParent()
        startRun()
        tutorialStep = 0
        selectedItem = nil
        phase = .placing
    }

    // MARK: - Input

    func handleTap(on entity: Entity, worldPoint: SIMD3<Float>) {
        if paused { return }
        switch phase {
        case .placing:
            for (id, pad) in tableHighlights where isEntity(entity, inside: pad) {
                var point = worldPoint
                if let table = tracking.tables[id] { point.y = table.center.y + 0.001 }
                placeBoard(at: point)
                return
            }

        case .building:
            if tapMarket(entity) { return }
            guard let board, isEntity(entity, inside: board) else { return }
            placeSelectedItem(at: board.convert(position: worldPoint, from: nil))

        case .wave, .tutorial:
            // Fallback controls for the simulator, or if hand tracking was declined.
            guard !tracking.handTrackingAvailable, let board else { return }
            if let enemy = enemy(owning: entity) {
                flick(enemy)
            } else if isEntity(entity, inside: board) {
                // Board taps alternate: slam when it's ready, otherwise ward.
                // In the ward training step, ward comes first.
                let local = board.convert(position: worldPoint, from: nil)
                let wantsWard = phase == .tutorial && tutorialStep == 2
                if wardCooldown <= 0 && (wantsWard || slamCooldown > 0) {
                    fireWard(at: SIMD3<Float>(local.x, 0.002, local.z), radius: 0.09)
                } else if slamCooldown <= 0 {
                    slam(at: SIMD3<Float>(local.x, 0, local.z))
                }
            }

        case .victory, .defeat:
            break
        }
    }

    func isEntity(_ entity: Entity, inside ancestor: Entity) -> Bool {
        var current: Entity? = entity
        while let node = current {
            if node === ancestor { return true }
            current = node.parent
        }
        return false
    }

    func enemy(owning entity: Entity) -> Enemy? {
        var current: Entity? = entity
        while let node = current {
            if let enemy = enemies[node.id] { return enemy }
            current = node.parent
        }
        return nil
    }

    // MARK: - Phases

    private func startTutorial(raiseByHand: Bool = false) {
        phase = .tutorial
        tutorialStep = 0
        if raiseByHand { beginCoreRaise() } else { spawnTrainingRaider() }
    }

    func spawnTrainingRaider() {
        spawnEnemy(.gnawling, at: SIMD3<Float>(0.12, 0, -0.07), stationary: true)
    }

    func advanceTutorial() {
        tutorialStep += 1
        switch tutorialStep {
        case 1:
            say("Nice throw!")
        case 2:
            say("Crushing! Now the Ward.")
            spawnWardDummies()
        default:
            finishTutorial()
        }
    }

    /// Shows the player where to act: over the practice raider, where to slam, where to ward.
    private func spawnWardDummies() {
        for p in [SIMD3<Float>(-0.15, 0, -0.1), SIMD3<Float>(-0.12, 0, -0.13), SIMD3<Float>(-0.18, 0, -0.13)] {
            spawnEnemy(.gnawling, at: p, stationary: true)
            effects.puff(at: p + SIMD3<Float>(0, 0.004, 0), color: Models.dirt, count: 4, size: 0.0025)
        }
    }

    private func updateTutorialHint() {
        guard phase == .tutorial, let board else {
            tutorialHint?.root.isEnabled = false
            return
        }
        if tutorialHint == nil || tutorialHint?.root.parent !== board {
            let hint = Models.tutorialHint()
            board.addChild(hint.root)
            tutorialHint = hint
        }
        guard let hint = tutorialHint else { return }
        let t = Float(clock)
        let dummies = enemies.values.filter { $0.isAlive && $0.stationary && $0.state == .idle }
        var spot: SIMD3<Float>
        var arrowHeight: Float = 0.06
        var ringRadius: Float = 0
        switch tutorialStep {
        case 0:
            guard let dummy = dummies.first else {
                hint.root.isEnabled = false
                return
            }
            spot = dummy.entity.position
        case 1:
            spot = SIMD3<Float>(0.06, 0, -0.08)
            arrowHeight = 0.09
            ringRadius = 0.05 + 0.012 * sin(t * 5)
        default:
            // Slammed or flicked the practice raiders instead of warding them: bring new ones.
            if !enemies.values.contains(where: { $0.isAlive && $0.stationary }) {
                spawnWardDummies()
                say("They'll be back. Make the triangle over them and hold.")
            }
            guard !dummies.isEmpty else {
                hint.root.isEnabled = false
                return
            }
            spot = dummies.map { $0.entity.position }.reduce(.zero, +) / Float(dummies.count)
            arrowHeight = 0.11
            ringRadius = 0.06 * min(1, 0.6 + wardHold / Tuning.wardHoldTime * 0.4)
        }
        hint.root.isEnabled = true
        hint.root.position = SIMD3<Float>(spot.x, 0, spot.z)
        hint.arrow.position = SIMD3<Float>(0, arrowHeight + 0.008 * sin(t * 4), 0)
        hint.arrow.orientation = simd_quatf(angle: t * 1.5, axis: SIMD3<Float>(0, 1, 0))
        hint.ring.isEnabled = ringRadius > 0
        hint.ring.position = SIMD3<Float>(0, 0.0015, 0)
        hint.ring.scale = SIMD3<Float>(ringRadius, 1, ringRadius)
    }

    func skipTutorial() {
        if coreRaise != nil { finishCoreRaise() }
        guard phase == .tutorial else { return }
        finishTutorial()
    }

    private func finishTutorial() {
        clearBattlefield()
        startRun()
        beginBuilding()
        say("Training done. Build your defenses, then start the wave.", for: 5)
    }

    struct WavePreviewEntry: Identifiable {
        let kind: EnemyKind
        let count: Int
        /// First time this raider shows up in the campaign.
        let isNew: Bool
        var id: String { kind.title(plural: false) }
    }

    /// The next wave's twist (endless mode only), for the HUD's preview.
    var nextWaveTwist: WaveTwist? { Waves.twist(for: wave + 1) }

    /// What the next wave will send, for the HUD's preview.
    var nextWavePreview: [WavePreviewEntry] {
        let next = wave + 1
        return Waves.preview(next, crowd: Tuning.crowd * runDifficulty.crowd).map {
            WavePreviewEntry(kind: $0.kind, count: $0.count, isNew: !endless && Waves.debut(of: $0.kind) == next && next > 1)
        }
    }

    private func beginBuilding() {
        phase = .building
        selectedItem = nil
        resetChain()
    }

    /// Kill chains belong to one wave: nothing carries over into the build phase or the next wave.
    private func resetChain() {
        chain = 0
        lastKillTime = -10
    }

    func startWave() {
        guard phase == .building else { return }
        resetChain()
        keepHitThisWave = false
        wave += 1
        spawnQueue = Waves.make(wave, crowd: Tuning.crowd * runDifficulty.crowd)
        waveClock = 0
        selectedItem = nil
        phase = .wave
        enemiesLeft = spawnQueue.count
        banner(endless ? "ENDLESS \(wave)" : "WAVE \(wave)")
        if let twist = Waves.twist(for: wave) {
            say("\(twist.title)! \(twist.detail)", for: 5)
        } else if !longbow.hinted && tracking.handTrackingAvailable {
            longbow.hinted = true
            say("Longbow: pinch both hands together, pull one back, aim along the arc, let go.", for: 6)
        }
        play(.horn)
    }

    private func checkWaveEnd() {
        let left = spawnQueue.count + enemies.count
        if left != enemiesLeft { enemiesLeft = left }
        guard spawnQueue.isEmpty, enemies.isEmpty else { return }
        if wave >= 3 && !keepHitThisWave { earn(.untouched) }
        if endless && wave >= 10 { earn(.endless10) }
        if !endless && wave >= Arena.totalWaves {
            earn(.victory)
            if runDifficulty == .hard { earn(.unbreakable) }
            runStars = GameController.stars(keepLeft: keepHP / keepMaxHP)
            phase = .victory
            recordRun()
            recordStars()
            banner("VICTORY")
            effects.floatText(runStars == 1 ? "1 STAR" : "\(runStars) STARS",
                              at: Arena.keepCenter + SIMD3<Float>(0, 0.12, 0.06), color: Models.gold,
                              size: 0.022, life: 4, hold: 3, rise: 0.01)
            play(.victory)
            return
        }
        let bonus = 40 + wave * 10
        embers += bonus
        beginBuilding()
        recordRun()
        banner("WAVE CLEARED")
        play(.clear)
        say("Wave \(wave) cleared! +\(bonus) credits", for: 4)
    }

    func damageKeep(_ amount: Float, from position: SIMD3<Float>) {
        guard phase == .wave else { return }
        keepHP = max(0, keepHP - amount)
        keepHitThisWave = true
        keepShake = 0.15
        effects.sparks(at: position + SIMD3<Float>(0, 0.02, 0))
        play(.keepHit, at: position)
        if keepHP <= 0 { defeat() }
    }

    private func defeat() {
        spawnQueue.removeAll()
        for enemy in Array(enemies.values) {
            effects.puff(at: enemy.entity.position + SIMD3<Float>(0, 0.015, 0), color: enemy.kind.skin)
            removeEnemy(enemy)
        }
        selectedItem = nil
        phase = .defeat
        recordRun()
        keepCrumble = 1.6
        banner("THE KEEP HAS FALLEN", color: UIColor(red: 1.0, green: 0.42, blue: 0.32, alpha: 1))
        play(.defeat)
        play(.crack)
    }

    /// From the victory screen: keep the board, keep the defenses, keep going.
    func continueEndless() {
        guard phase == .victory else { return }
        endless = true
        embers += 100
        beginBuilding()
        say("Endless mode. Every wave grows. +100 credits to prepare.", for: 5)
    }

    func restart() {
        clearBattlefield()
        startRun()
        restoreKeep()
        beginBuilding()
    }

    func mendKeep() {
        guard phase == .building, embers >= Tuning.mendCost, keepHP < keepMaxHP else { return }
        embers -= Tuning.mendCost
        keepHP = min(keepMaxHP, keepHP + Tuning.mendAmount)
        effects.sparks(at: Arena.keepCenter + SIMD3<Float>(0, 0.1, 0))
        play(.build)
    }

    /// Removes raiders, defenses, projectiles and effects. Keeps the board and keep.
    func clearBattlefield() {
        for i in hands.indices { hands[i].grabbed = nil }
        clearBow()
        clearGauntlet()
        for r in rising { r.entity.scale = r.base }
        rising.removeAll()
        enemies.values.forEach { $0.entity.removeFromParent() }
        enemies.removeAll()
        walls.forEach { $0.entity.removeFromParent() }
        walls.removeAll()
        brambles.forEach { $0.entity.removeFromParent() }
        brambles.removeAll()
        towers.forEach { $0.entity.removeFromParent() }
        towers.removeAll()
        wardens.forEach { $0.entity.removeFromParent() }
        wardens.removeAll()
        arrows.forEach { $0.entity.removeFromParent() }
        arrows.removeAll()
        effects.clear()
        spawnQueue.removeAll()
        bossHealth = nil
        slamCooldown = 0
        wardCooldown = 0
        wardHold = 0
        resetChain()
        keepShake = 0
        reachMarker?.isEnabled = false
        slamMarker?.isEnabled = false
        restoreKeep()
    }
}
