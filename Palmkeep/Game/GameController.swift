import Foundation
import SwiftUI
import RealityKit
import UIKit
import simd

/// A floating label, drawn by SwiftUI in a RealityView attachment (crisp text, real type),
/// anchored to a point on the board that the game animates.
struct Popup: Identifiable, Equatable {
    static let maxCallouts = 4
    enum Style: Equatable {
        /// A punchy word: "OFF THE BOARD", "+1".
        case callout
        /// A big one in the middle of the board, while nothing's going on there: "3", "FIGHT!".
        case banner
        /// All the big news of a fight, over the scoreboard: the arena's name, "TOWER DOWN", "BOSS INCOMING", "VICTORY".
        case headline
        /// Tutorial cue, stays until removed.
        case hint
    }
    enum Tone: Equatable { case white, cyan, red, gold, magenta, lime }

    let id: Int
    let text: String
    let style: Style
    let tone: Tone
    var detail: String?
    /// Seconds on screen, the last few moments of them fading out.
    var life: Float = 1
    static let fadeTime: Float = 0.2
    /// Seconds it takes to slow down on its way up, however long it stays: one that's there already never catches up with a newer
    /// one over it.
    static let climb: Float = 1.3
    var leaving = false
    /// A hint's moving picture of the move it asks for.
    var lesson: Lesson?
    var attachmentID: String { "pop-\(id)" }
    /// Half a callout's plate, across and up, on the board: 1,360 points to the metre, about 15 of them to a letter and 10 to one
    /// of its second line's.
    var half: SIMD2<Float> {
        SIMD2<Float>(max(Float(text.count) * 15, Float(detail?.count ?? 0) * 10) + 44, detail == nil ? 57 : 85) / 2720
    }
}

struct BattleResult: Equatable {
    var won: Bool
    var stars: Int
    var scrap: Int
    var unlocked: CardKind?
    var newBest: Bool
    var flicks: Int
    var ringOuts: Int
    var shockKills: Int
    var bestCombo = 0
    var challengeMet = false
    /// Met for the first time: pays Challenge.reward.
    var challengeNew = false
    /// The Gauntlet round this was, if it was one.
    var gauntletRound: Int?
    /// A Last Stand: the waves it held (all of them if won). A Boss Rush: the warlords it beat, and how long it took (seconds).
    var siegeWaves: Int?
    var rushTime: Int?
    /// This win opened the Gauntlet, Scrap Ball or Boss Rush.
    var gauntletOpened = false
    var ballOpened = false
    var rushOpened = false
    /// A Scrap Ball match: how it ended, whether it's a side you'd never beaten, and what your finger and your hand did.
    var ball: BallMatch?
    var ballNew = false
    var shots = 0, saves = 0
    /// Gauntlet elites flicked off the table.
    var elites = 0
    /// Feats this battle completed (their scrap is already paid).
    var feats: [Feat] = []
}

/// What you've done this battle.
struct BattleStats {
    var flicks = 0, ringOuts = 0, deployed = 0, strikes = 0, bestCombo = 0, supplies = 0, crateBombs = 0
    var bombTosses = 0, hacks = 0, elites = 0, interrupts = 0, pitDrops = 0
    /// Shockbots shot, and robots they finished off.
    var shockbots = 0, shockKills = 0
    /// Times you've slammed your table, and the most robots one of them threw.
    var slams = 0, bestSlam = 0
    /// Robots you've flicked into a Bumper, and out of a Magnet's pile.
    var bonks = 0, piled = 0
    /// Packs of crawlers sent at you, and how many you've got off your hands.
    var crawlerPacks = 0, crawlers = 0
    /// Scrap Ball: what your own finger shot at goal, and what your hand kept out of yours.
    var shots = 0, saves = 0
}

/// Runs the game: placing the board, the battle, the results. Driven once per frame by
/// `update(dt:)` from the RealityView.
@MainActor
@Observable
final class GameController {
    // MARK: - State the UI reads

    var phase: GamePhase = .placing
    var levelID = 1
    var level: Level {
        let base = gauntlet?.level ?? ball.map { League.level($0.foe) } ?? (siege.map { $0.rush ? Siege.rushLevel : Siege.level } ?? (lab ? Campaign.lab : Campaign.level(levelID)))
        return lab ? base : difficulty.apply(to: base)
    }
    /// The Room Lab sandbox (GameController+Lab), its Rogue AI switch, and whether fallen robots climb back.
    var lab = false
    var labAI = false
    var labClimbBack = true
    /// Whose turn it is when you call a boss in.
    var labNextBoss = Boss.foreman
    /// The endless run under way, if you're in the Gauntlet instead of the campaign.
    var gauntlet: GauntletRun?
    /// Last Stand under way (Siege.swift), and its scoreboard line.
    var siege: SiegeRun?
    var siegeLine = ""
    @ObservationIgnored var siegeClock = SiegeClock()
    @ObservationIgnored var siegeGate: Entity?
    /// A Scrap Ball match under way (Ball.swift), and its field (GameController+Ball).
    var ball: BallMatch?
    @ObservationIgnored var pitch: Pitch?
    /// This battle's arena (see Map.swift).
    var mapLayout: MapLayout = .docks
    var progress = Progress.load()
    /// Your energy, shown on the tray (updated in small steps, not every frame).
    /// The energy the tray shows, in quarter steps (a finer step re-rendered the tray for nothing).
    var energyShown: Double = Double(Tuning.startEnergy) {
        didSet {
            let whole = Int(energyShown + 0.001)
            if whole != energyWhole { energyWhole = whole }
        }
    }
    /// Whole energy: what the cards' cost badges and the tray's number need, changing once a point.
    var energyWhole = Int(Tuning.startEnergy)
    var hand: [CardKind?] = [nil, nil, nil, nil]
    var nextCard: CardKind?
    /// The card you've just won, on its way out of their wreck (GameController+Prize).
    var prizeCard: CardKind?
    var secondsLeft = Int(Tuning.battleLength)
    var overtime = false
    var countdown: Int?
    /// Stars each side has taken (turrets 1 each, core all 3).
    var playerStars = 0
    var enemyStars = 0
    /// Yours that have reached the scoreboard (GameController+Stars).
    var starsShown = 0
    @ObservationIgnored var starFlights: [StarFlight] = []
    /// 0...1 per base building: player left, core, right; enemy left, core, right.
    /// Read by the 3D health bars each frame, not by SwiftUI: no need to observe it.
    @ObservationIgnored var structureHealth: [Double] = Array(repeating: 1, count: 6)
    /// How much of each base is left, for the scoreboard. In fortieths: each change redraws it.
    var baseLeft = BaseLeft()
    @ObservationIgnored var healthBars: [HealthBar] = []
    var flickCharges = Tuning.flickCharges
    /// Blows of your hands your fist is charged with, of `Tuning.slamCost` (GameController+Slam).
    var fistCharge = 0
    var flickRefill: Double = 0
    var popups: [Popup] = []
    var result: BattleResult?
    var paused = false
    /// A crawler is on one of your hands.
    var handJammed = false
    /// Which hand slot is picked up (dragged or tapped), for the tray's highlight.
    var activeSlot: Int?
    /// Bumped whenever the board is rebuilt, so the view re-mounts its attachments.
    var boardVersion = 0
    var tutorialStep: Int?
    var bossUp: BossUp?
    /// Seconds to the next building a boss takes the power of, or gives it back to (GameController+Boss).
    @ObservationIgnored var drainWait: Float = 0
    // MARK: - Settings (persisted)

    var soundEffectsOn = Prefs.bool(Prefs.soundEffects, default: true) {
        didSet {
            UserDefaults.standard.set(soundEffectsOn, forKey: Prefs.soundEffects)
            sounds.effectsOn = soundEffectsOn
        }
    }
    var musicOn = Prefs.bool(Prefs.music, default: true) {
        didSet {
            UserDefaults.standard.set(musicOn, forKey: Prefs.music)
            sounds.musicOn = musicOn
        }
    }
    var handGlowOn = Prefs.bool(Prefs.handGlow, default: false) {
        didSet { UserDefaults.standard.set(handGlowOn, forKey: Prefs.handGlow) }
    }
    /// Raising a forearm brings your cards to it from the tray (GameController+Forearm).
    var cardsOnArm = Prefs.bool(Prefs.cardsOnArm, default: false) {
        didSet { UserDefaults.standard.set(cardsOnArm, forKey: Prefs.cardsOnArm) }
    }
    @ObservationIgnored let armDeck = ArmDeck()
    /// How much of the board is drawn: the slab, just the lanes, or nothing (the bare table).
    /// Easy, Normal or Hard: scales every level (Settings, and the brief).
    var difficulty = Difficulty.saved {
        didSet { UserDefaults.standard.set(difficulty.rawValue, forKey: Prefs.difficulty) }
    }
    var boardLook = Prefs.savedBoardLook() {
        didSet {
            UserDefaults.standard.set(boardLook.rawValue, forKey: Prefs.boardLook)
            applyBoardLook()
        }
    }
    /// Whether the slab is out (the deck sits its thickness above the table).
    var boardSlabOn: Bool { boardLook == .board || inCity }
    /// The board's size: what its table made it, or what you made it.
    var boardSize: Float = Prefs.float(Prefs.boardSize, default: 1) {
        didSet { UserDefaults.standard.set(boardSize, forKey: Prefs.boardSize) }
    }
    /// You gave the board its size yourself: the next one comes at `boardSize`, and `boardWidth` wide (`Layout.halfWidth`; 0 is
    /// whatever the table gives it), not as big as the table.
    @ObservationIgnored var boardSized = Prefs.bool(Prefs.boardSized, default: false) {
        didSet { UserDefaults.standard.set(boardSized, forKey: Prefs.boardSized) }
    }
    @ObservationIgnored var boardWidth: Float = Prefs.float(Prefs.boardWidth, default: 0) {
        didSet { UserDefaults.standard.set(boardWidth, forKey: Prefs.boardWidth) }
    }
    /// What becomes of your room while you fight.
    var roomLight = RoomLight(rawValue: UserDefaults.standard.string(forKey: Prefs.roomLight) ?? "") ?? .soft {
        didSet {
            UserDefaults.standard.set(roomLight.rawValue, forKey: Prefs.roomLight)
            if oldValue != .city { homeLight = oldValue }
        }
    }
    /// What became of it before you moved out to the city.
    @ObservationIgnored private(set) var homeLight = RoomLight.soft
    /// You've asked for the city before the fight: your room is going dark.
    var cityCalled = false
    /// The fight is out in Neon City (GameController+City): which one it is, and how long it's been (s) since your room began to go dark.
    var inCity = false
    @ObservationIgnored var cityOut: City?
    @ObservationIgnored var cityTime: Float = 0
    /// Above your table, tilted toward you, rather than lying on it: for a table with things on it.
    var boardFloats = Prefs.bool(Prefs.boardFloats, default: false) {
        didSet { UserDefaults.standard.set(boardFloats, forKey: Prefs.boardFloats) }
    }
    /// How big it is in your room, in whole centimetres: across, and from you to them.
    var boardSpan = SIMD2<Int>(0, 0)
    /// Its size and place are out on the brief (behind the "Board" button there).
    var boardSettingsOpen = false
    /// 0.5 (needs a sharp snap) ... 1.5 (a lazy flick will do).
    var flickSensitivity: Float = Prefs.float(Prefs.flickSensitivity, default: 1) {
        didSet { UserDefaults.standard.set(flickSensitivity, forKey: Prefs.flickSensitivity) }
    }
    /// Off for the DEBUG demo autopilot, so staged runs don't save progress.
    static var persistsProgress = true

    // MARK: - Scene

    let tracking: TrackingService
    let root: Entity
    let effects: Effects
    let sounds: SoundBank
    @ObservationIgnored var board: Entity?
    @ObservationIgnored var handles: Entity?
    @ObservationIgnored var tray: Entity?
    @ObservationIgnored var cards: [CardSlot?] = [nil, nil, nil, nil]
    @ObservationIgnored var nextCardEntity: Entity?
    @ObservationIgnored var ghost: Ghost?
    @ObservationIgnored var tableHighlights: [UUID: Entity] = [:]
    @ObservationIgnored var subscriptions: [EventSubscription] = []
    @ObservationIgnored var touch = TableTouch()
    @ObservationIgnored var gloves: [Glove?] = [nil, nil]
    /// Your hands this frame as they're drawn on (`TrackingService.handsToDraw`).
    @ObservationIgnored var drawnHands: [HandPose?] = [nil, nil]
    /// Without the gloves: a light between thumb and middle finger while a flick is loaded.
    @ObservationIgnored var flickTips: [Entity?] = [nil, nil]
    /// What's on your hands, in the scene as it really is, however far you lean in (GameController+LeanIn).
    let worn = Entity()
    @ObservationIgnored var lean = LeanIn()
    @ObservationIgnored var boardPose = BoardPose(position: .zero, yaw: 0, scale: 1)
    /// 0 lying on the table, 1 floating, or on its way.
    @ObservationIgnored var floating: Float = 0
    /// How wide the board in the scene was built (`Layout.halfWidth` runs ahead of it mid-drag).
    @ObservationIgnored var builtHalfWidth = Layout.defaultHalfWidth
    @ObservationIgnored var handleDrag: HandleDrag?
    @ObservationIgnored var boardGrab: BoardGrab?
    /// Both hands had the board: what's left of a one-hand drag doesn't count until it's let go.
    @ObservationIgnored var dragSpent = false
    @ObservationIgnored var pinchStart: Float?
    /// The system's pinches that are over, and for how long (`clearPinches`).
    @ObservationIgnored var pinchesOver: [SystemPinch: Float] = [:]
    @ObservationIgnored var placingTime: Float = 0
    /// The table the board was fitted to, as ARKit had it then, and how long ago the board went down.
    @ObservationIgnored var fittedTable: TableSurface?
    @ObservationIgnored var tableWatch = TableWatch()
    @ObservationIgnored var sincePlaced: Float = 0
    /// You've moved, sized or turned it: it's yours now, and stays where you put it.
    @ObservationIgnored var boardMoved = false
    /// Off in the headless placement checks, which place the board themselves.
    static var autoPlaces = true
    @ObservationIgnored var tutorialProps: [Entity] = []
    /// How long the lesson's present step has been going.
    @ObservationIgnored var tutorialClock: Float = 0
    /// When the tutorial stops waiting for you to use the slingshot.
    @ObservationIgnored var tutorialSlingEnds: Float = 0
    /// How long the lesson has run: the fight's own clock waits for it.
    @ObservationIgnored var lessonTime: Float = 0
    /// SwiftUI attachments the view handed us, by id, and the board-space spot each one sits at.
    @ObservationIgnored var mounted: [String: Entity] = [:]
    @ObservationIgnored var popupAnchors: [Int: PopupAnchor] = [:]
    @ObservationIgnored var nextPopupID = 1

    // MARK: - Simulation

    @ObservationIgnored var combatants: [Combatant] = []
    @ObservationIgnored var projectiles: [Projectile] = []
    /// Landed shots, hidden and kept for the next (GameController+Combat): one bolt per shot fired
    /// was a stream of entities made and torn down all fight long.
    @ObservationIgnored var spareShots: [String: [Entity]] = [:]
    @ObservationIgnored var pendingSpells: [(card: CardKind, team: Team, at: SIMD3<Float>, delay: Float, level: Int, echo: Bool)] = []
    @ObservationIgnored var hands: [HandRuntime] = [HandRuntime(), HandRuntime()]
    /// Your robots at your edge after a win (GameController+Bump).
    @ObservationIgnored var homecoming: Homecoming?
    @ObservationIgnored var heralds: [Herald] = []
    @ObservationIgnored var prize: Prize?
    /// When one of them last came down on your table. (The system may take a fist for a pinch.)
    @ObservationIgnored var slammedAt: Double = -10
    /// When a charged one last glowed.
    @ObservationIgnored var fistBreath: Double = -10
    @ObservationIgnored var clock: Double = 0
    @ObservationIgnored var battleTime: Float = 0
    @ObservationIgnored var energy: Float = Tuning.startEnergy
    @ObservationIgnored var deck: [CardKind] = []
    @ObservationIgnored var ai = EnemyAI()
    /// Slow motion after a big moment: remaining real seconds and the time scale.
    @ObservationIgnored var slowMo: (left: Float, scale: Float) = (0, 1)
    /// How hard the board is shaking, 0 to 1 (`rattle`).
    @ObservationIgnored var jolt: Float = 0
    /// Seconds until hurt buildings puff again (`smoulder`).
    @ObservationIgnored var nextPuff: Float = 0
    @ObservationIgnored var flickTimer: Float = 0
    @ObservationIgnored var stats = BattleStats()
    /// Ring-outs in a row (GameController+Drops), and the time left to add another.
    @ObservationIgnored var combo = 0
    @ObservationIgnored var comboTimer: Float = 0
    @ObservationIgnored var supply: SupplyDrop?
    @ObservationIgnored var nextSupply = Tuning.firstSupply
    /// Grid events (GameController+Events): the one running, the last one, when the next comes.
    @ObservationIgnored var activeEvent: ActiveEvent?
    @ObservationIgnored var lastEvent: GridEvent?
    @ObservationIgnored var nextEvent = Tuning.firstEvent
    /// Hover traffic's cars and their lanes, while it runs (GameController+Traffic).
    @ObservationIgnored var traffic: [TrafficRun] = []
    /// Skyway flybys overhead (scenery), and the seconds to the next.
    @ObservationIgnored var flybys: [Flyby] = []
    @ObservationIgnored var nextFlyby: Float = 3
    /// The running event on the scoreboard ("Hover traffic 4s"), nil when there's none.
    var eventLine: String?
    /// The card whose mod an upgrade just switched on (the deck screen celebrates it).
    var modUnlocked: CardKind?
    /// The bonus goal's live line on the scoreboard, and whether it's met (true), lost (false) or open (nil).
    var challengeLine = ""
    var challengeState: Bool?
    @ObservationIgnored var bossSpawned = false
    /// The room around the table (GameController+Room) and what's going on out there.
    @ObservationIgnored var room = Room()
    @ObservationIgnored var roomStats = RoomStats()
    @ObservationIgnored var breach: Breach?
    /// The results' 3D stars (GameController+Trophy), and how many have landed: the panel lights its own as they do.
    @ObservationIgnored var trophy: Trophy?
    var starsLanded = 0
    @ObservationIgnored var closedBreaches: [ClosedBreach] = []
    @ObservationIgnored var nextBreach = Tuning.firstBreach
    @ObservationIgnored var nest: Nest?
    @ObservationIgnored var nextNest = Tuning.firstNest
    @ObservationIgnored var pods: [DropPod] = []
    @ObservationIgnored var nextPod = Tuning.firstPod
    /// Crawlers (GameController+Crawlers): when the next pack comes, whose hand a card is in, whether
    /// this pinch was made with a jammed hand, and when it last said so.
    @ObservationIgnored var nextCrawlers = Tuning.firstCrawlers
    @ObservationIgnored var carryingHand: Int?
    /// A card taken off your arm (GameController+Forearm), and when the last one was let go.
    @ObservationIgnored var carry: CardCarry?
    @ObservationIgnored var carryEnded: Double = -10
    @ObservationIgnored var pinchRefused = false
    @ObservationIgnored var lastJamHint: Double = -10
    /// Where the buildings stood at the last step (`solids`): robots steer round them.
    @ObservationIgnored var walls: [(at: SIMD2<Float>, radius: Float)] = []
    /// The warmed-up models, in the scene but tiny and under the table, until the battle starts.
    @ObservationIgnored var warmRack: Entity?
    /// The fight's first breach portal, built during the brief at the size this board needs.
    @ObservationIgnored var sparePortal: (entity: Entity, radius: Float, name: String)?
    /// Buzzsaws rolling down the board.
    @ObservationIgnored var saws: [Buzzsaw] = []
    @ObservationIgnored var magnets: [Magnet] = []
    /// The slingshot on your core and its three shockbots (GameController+Sling).
    @ObservationIgnored var sling: Sling?
    /// What's cut into the deck and lies under it (Depths.swift), and the deck's look the slab was built with.
    @ObservationIgnored var depths: Depths?
    @ObservationIgnored var slabSkin: String?
    /// What the half of it wore whose core fell, and whose lights went out with it (`Slab.putOut`).
    @ObservationIgnored var slabOut: Art.Look = []
    @ObservationIgnored var boardDressed = false
    /// Robot models built ahead for the cards this fight can bring, by `stockKey`.
    @ObservationIgnored var unitStock: [String: [(root: Entity, visual: Entity, puppet: Puppet?)]] = [:]
    /// How many of each there should be: a squad.
    @ObservationIgnored var stockPlan: [String: (card: CardKind, team: Team, art: String?, count: Int)] = [:]
    /// Frames until the next one may be built.
    @ObservationIgnored var restockIn = 0
    @ObservationIgnored var lastAlarm: Double = -10
    @ObservationIgnored var countdownTimer: Float = 0
    @ObservationIgnored var endTimer: Float?
    @ObservationIgnored var pendingResult: BattleResult?
    /// Demo screenshots: stops the world without the pause panel.
    @ObservationIgnored var photoFreeze = false
    #if DEBUG
    /// The simulator's camera can't look down at a table: the demo stands the board up in front of it, and there it stays.
    @ObservationIgnored var posedForCamera: (SIMD3<Float>, simd_quatf, SIMD3<Float>)?
    /// And from close up, with nothing but the board and what's on it.
    @ObservationIgnored var bareForCamera = false
    #endif
    /// Which way the scoreboard and the big panel face, on the board: straight up. The demo, which tips the board, turns them back.
    @ObservationIgnored var panelTurn = simd_quatf(angle: 0, axis: SIMD3<Float>(1, 0, 0))

    init(tracking: TrackingService) {
        self.tracking = tracking
        self.root = Entity()
        self.effects = Effects()
        self.sounds = SoundBank()
        root.name = "Palmkeep"
        effects.ground = { [weak self] in self?.landing(at: $0) ?? 0 }
        sounds.effectsOn = soundEffectsOn
        sounds.musicOn = musicOn
        levelID = progress.nextLevel
    }

    // MARK: - Pause

    var canPause: Bool { phase == .battle && result == nil }

    func pause() {
        guard canPause, !paused else { return }
        paused = true
        setPuppetsPaused(true)
        cancelDrag()
        handles?.isEnabled = true
    }

    func resume() {
        guard paused else { return }
        paused = false
        // The board may have moved while paused.
        room = scanRoom()
        setPuppetsPaused(false)
        handles?.isEnabled = false
    }

    func setPuppetsPaused(_ pause: Bool) {
        for unit in combatants { unit.puppet?.setPaused(pause) }
    }

    /// Plays a spatial sound at a board-local position.
    func play(_ sound: Sound, at local: SIMD3<Float> = .zero) {
        Profile.measure("sound \(sound)") { sounds.play(sound, at: local, in: board) }
    }

    /// Fights started this session: each one gets the next battle track, and the menu and
    /// overtime tracks take turns, so the music doesn't repeat fight after fight.
    @ObservationIgnored var fightsPlayed = 0

    var musicForPhase: SoundBank.Music? {
        let m = SoundBank.Music.self
        switch phase {
        case .placing: return nil
        case .ready, .results: return m.menus[fightsPlayed % m.menus.count]
        // (Decided: the last of it is heard on its own.)
        case .battle where endTimer != nil: return nil
        // A boss has its own, from the moment it lands. Until then there's only the pod to hear.
        case .battle where bossUp != nil: return bossUp!.health < Double(Tuning.enrageAt) ? .overdrive : .boss
        case .battle where pods.contains { $0.boss != nil }: return nil
        case .battle: return overtime || ball?.golden == true ? m.overtimes[fightsPlayed % m.overtimes.count]
                                                              : m.battles[fightsPlayed % m.battles.count]
        }
    }

    // MARK: - Frame loop

    /// What a frame costs: the game's own CPU time per update, and frames that came late.
    struct FrameStats {
        var frames = 0
        var totalMS: Double = 0
        var worstMS: Double = 0
        /// Frames whose gap was over 1.5× a 90 Hz frame.
        var late = 0
        var averageMS: Double { frames == 0 ? 0 : totalMS / Double(frames) }
        var summary: String {
            String(format: "update avg %.2f ms, worst %.2f ms, late frames %d of %d", averageMS, worstMS, late, frames)
        }
    }
    @ObservationIgnored var frameStats = FrameStats()
    /// The headset can't keep up, or is hot (GameController+Strain).
    @ObservationIgnored var strain = Strain()
    @ObservationIgnored var sparing = false {
        didSet {
            effects.budget = sparing ? Tuning.effectsSparing : Tuning.effectsAtOnce
            cityOut?.sparing = sparing
        }
    }
    @ObservationIgnored var isHot: () -> Bool = {
        #if os(visionOS)
        return ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
        #else
        return false
        #endif
    }

    func update(dt rawDT: Float) {
        let started = DispatchTime.now().uptimeNanoseconds
        defer {
            let ms = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
            frameStats.frames += 1
            frameStats.totalMS += ms
            frameStats.worstMS = max(frameStats.worstMS, ms)
            if rawDT > 1.5 / 90 { frameStats.late += 1 }
            Profile.endFrame(ms, since: rawDT)
        }
        watchStrain(rawDT)
        let realDT = min(max(rawDT, 0), 1.0 / 30.0)
        clock += Double(realDT)
        leanIn(dt: realDT)
        // A shaken board is back in its place while this frame reads your hands against it.
        if jolt > 0 { poseBoard() }
        defer { shakeBoard(dt: realDT) }
        Profile.measure("sound") {
            sounds.update(dt: realDT)
            if phase != .battle || paused { sounds.preloadStep() }
            sounds.music(musicForPhase, in: root)
        }
        // (A label stays for its picture: taking one in the simulator lasts longer than most of them do.)
        if !photoFreeze { Profile.measure("popups") { tickPopups(dt: realDT) } }
        Profile.measure("gloves") { updateGloves(dt: realDT) }
        if phase == .placing {
            syncTableHighlights()
            updateTouchPlacement(dt: realDT)
            autoPlace(dt: realDT)
            return
        }
        guard board != nil else { return }
        keepPlace()
        followTable(dt: realDT)
        clearPinches(dt: realDT)
        updateTwoHandGrab(dt: realDT)
        updateFloating(dt: realDT)
        Profile.measure("tray") {
            updateArmDeck(dt: realDT)
            animateTray(dt: realDT)
        }
        Profile.measure("panels") {
            layoutPanels()
            updateHealthBars(dt: realDT)
        }
        poseCrawlers(dt: realDT)
        if paused || photoFreeze { return }
        tickStars(dt: realDT)
        tickHeralds(dt: realDT)
        tickPrize(dt: realDT)
        // Slow motion when a building falls: the world runs slow, the clock and UI don't.
        var tempo: Float = 1
        if slowMo.left > 0 {
            slowMo.left -= realDT
            tempo = slowMo.scale
        }
        let dt = realDT * tempo
        for c in combatants { c.puppet?.tempo = tempo * (endTimer == nil ? 1 : Self.decidedTempo) }
        breach?.marchers.forEach { $0.puppet?.tempo = tempo }
        Profile.measure("effects") {
            effects.eye = local(viewer().eye)
            effects.update(dt: dt, tempo: tempo)
        }
        Profile.measure("depths") { depths?.tick(dt: dt, eye: effects.eye) }
        if phase == .battle {
            tickBattle(dt: dt, realDT: realDT)
        } else {
            // Units idle on the board between battles (results screen): keep them animating.
            for unit in combatants { unit.tickVisual(dt: dt) }
            moveSling(dt: dt)
            restBall(dt: dt)
            // Wall time, not the clamped step: a slow frame mustn't hold the stars back.
            tickTrophy(dt: min(max(rawDT, 0), 0.25))
            tickHomecoming(dt: dt)
        }
        if DispatchTime.now().uptimeNanoseconds - started < 4_000_000 { restock() }
    }

    // MARK: - Popups

    struct PopupAnchor {
        let entity: Entity
        var age: Float = 0
        let life: Float
        let rise: Float
        /// A headline hangs so many points over the scoreboard, and goes up with it when a boss or an event joins in.
        var over: Float?
    }

    /// Shows a floating label at a board-local point.
    @discardableResult
    func popup(_ text: String, at p: SIMD3<Float>, style: Popup.Style = .callout, tone: Popup.Tone = .white,
               detail: String? = nil, life: Float? = nil, lesson: Lesson? = nil) -> Int {
        guard let board else { return 0 }
        // One big one at a time in the middle of the board, and one over the scoreboard.
        if style == .banner || style == .headline {
            for old in popups where old.style == style { removePopup(old.id) }
        }
        // Said again in the same place, it's one label, not two.
        if style == .callout, let same = popups.first(where: { $0.text == text && $0.style == style
            && simd_distance(popupAnchors[$0.id]?.entity.position ?? p, p) < 0.1 }) { removePopup(same.id) }
        // Keep the scene readable (and light: every label is a SwiftUI attachment): at most a
        // few callouts at once, the oldest giving way.
        let small = popups.filter { $0.style == .callout }
        if style == .callout && small.count >= Popup.maxCallouts, let oldest = small.first { removePopup(oldest.id) }
        let id = nextPopupID
        nextPopupID += 1
        let anchor = Entity()
        anchor.name = "popup-\(id)"
        anchor.components.set(BillboardComponent())
        anchor.position = p
        board.addChild(anchor)
        let lifetime: Float
        let rise: Float
        switch style {
        case .callout: lifetime = life ?? Popup.climb; rise = 0.02
        case .banner: lifetime = life ?? 1.8; rise = 0.004
        case .headline: lifetime = life ?? 2.4; rise = 0
        case .hint: lifetime = life ?? 3600; rise = 0
        }
        let label = Popup(id: id, text: text, style: style, tone: tone, detail: detail, life: lifetime, lesson: lesson)
        if style == .callout { anchor.position.y += lift(label, at: p) }
        popupAnchors[id] = PopupAnchor(entity: anchor, life: lifetime, rise: rise)
        popups.append(label)
        return id
    }

    /// A callout about a robot, over its head: any lower and a big one's own body hides it.
    @discardableResult
    func popup(_ text: String, over c: Combatant, tone: Popup.Tone, detail: String? = nil, life: Float? = nil) -> Int {
        popup(text, at: c.position + SIMD3<Float>(0, c.crown + (detail == nil ? 0.022 : 0.032), 0), tone: tone, detail: detail, life: life)
    }

    /// How far up a callout at `p` has to go so it covers none that's already there, as you see them.
    private func lift(_ label: Popup, at p: SIMD3<Float>) -> Float {
        let eye = effects.eye, far = simd_distance(eye, p), back = (eye - p) / max(far, 0.001)
        let side = simd_cross(SIMD3<Float>(0, 1, 0), back), slant = simd_length(side)
        guard slant > 0.05 else { return 0 }    // seen from right above
        let across = side / slant, up = simd_cross(back, across)
        // The others as they stand on this one's own plane, the lowest first.
        let others = popups.compactMap { other -> (at: SIMD2<Float>, half: SIMD2<Float>)? in
            guard other.style == .callout, !other.leaving, let q = popupAnchors[other.id]?.entity.position else { return nil }
            let scale = far / max(simd_dot(eye - q, back), 0.05)
            return (SIMD2<Float>(simd_dot(q - p, across), simd_dot(q - p, up)) * scale, other.half * scale)
        }.sorted { $0.at.y < $1.at.y }
        var high: Float = 0
        for other in others {
            let room = other.half + label.half, over = other.at.y - high
            // New ones rise faster, so one that starts under another needs a little more room.
            if abs(other.at.x) < room.x, over < room.y + 0.012, over > -room.y { high = other.at.y + room.y + 0.003 }
        }
        return high / max(slant, 0.3)
    }

    func removePopup(_ id: Int) {
        popupAnchors[id]?.entity.removeFromParent()
        popupAnchors[id] = nil
        popups.removeAll { $0.id == id }
        mounted["pop-\(id)"] = nil
    }

    /// What it was about is over.
    func hush(_ text: String) { popups.filter { $0.text == text }.forEach { removePopup($0.id) } }

    private func tickPopups(dt: Float) {
        var expired: [Int] = []
        for (id, var anchor) in popupAnchors {
            anchor.age += dt
            if let over = anchor.over {
                let y = anchor.entity.position.y, goal = headlineSpot(over).y
                anchor.entity.position.y = anchor.age < 0.15 ? goal : y + (goal - y) * min(12 * dt, 1)
            } else {
                anchor.entity.position.y += anchor.rise * dt * max(0.2, 1 - anchor.age / Popup.climb)
            }
            popupAnchors[id] = anchor
            if anchor.age >= anchor.life {
                expired.append(id)
            } else if anchor.age >= anchor.life - Popup.fadeTime, let k = popups.firstIndex(where: { $0.id == id && !$0.leaving }) {
                popups[k].leaving = true
            }
        }
        expired.forEach(removePopup)
    }

    /// Called by the view for each SwiftUI attachment it has: puts it where it belongs.
    func mount(_ id: String, _ entity: Entity) {
        if id.hasPrefix("face-") {
            // A card's picture, lying on its plate; "face-next" is the one that's coming, "face-prize" one you've won.
            let plate = Int(id.dropFirst(5)).map { cards[$0]?.face } ?? (id == "face-prize" ? prize?.face : nextCardEntity?.findEntity(named: "cardFace"))
            guard let plate else {
                entity.removeFromParent()
                return
            }
            if entity.parent !== plate {
                entity.removeFromParent()
                plate.addChild(entity)
                entity.position = SIMD3<Float>(0, 0.0003, 0)
                entity.orientation = simd_quatf(angle: -.pi / 2, axis: SIMD3<Float>(1, 0, 0))
                entity.scale = SIMD3<Float>(repeating: 1 / Self.cardDetail)
            }
            mounted[id] = entity
            return
        }
        if id.hasPrefix("pop-") {
            guard let n = Int(id.dropFirst(4)), let anchor = popupAnchors[n]?.entity else { return }
            if entity.parent !== anchor {
                entity.removeFromParent()
                anchor.addChild(entity)
                entity.position = .zero
            }
            mounted[id] = entity
            return
        }
        guard let board else {
            entity.removeFromParent()
            return
        }
        if entity.parent !== board {
            entity.removeFromParent()
            board.addChild(entity)
        }
        mounted[id] = entity
        layoutPanels()
    }

    /// The most the scoreboard ever fills, in points.
    static let scoreboardHeight: Float = 320

    /// How many times bigger than its plate a card's picture is laid out, so it's sharp when you lean in.
    static let cardDetail: Float = 2

    /// Where the fixed panels float, in board space.
    func layoutPanels() {
        #if DEBUG
        if bareForCamera {
            // Off and staying off: panels switched on and off again every frame choke the simulator's display.
            // (A card's face goes with the tray: switched off by itself, nothing switches it on again.)
            for (id, panel) in mounted where !id.hasPrefix("face-") && panel.isEnabled { panel.isEnabled = false }
            if let tray, tray.isEnabled { tray.isEnabled = false }
            return
        }
        #endif
        let tilt = simd_quatf(angle: -0.5, axis: SIMD3<Float>(1, 0, 0))
        for (id, entity) in mounted where !id.hasPrefix("pop-") && !id.hasPrefix("face-") {
            switch id {
            case "scoreboard":
                // High enough to clear their core and its health bar; hidden under the pause panel. It stands on its lower
                // edge: what joins it pushes it up, not down over a boss.
                entity.position = Self.scoreboardFoot + SIMD3<Float>(0, Self.scoreboardHeight / 2720, 0)
                entity.orientation = panelTurn
                entity.isEnabled = phase == .battle && !paused
            case "panel":
                // Stands behind the far edge like a big screen, on a foot that clears their core: what opens in it pushes it
                // up. (The tallest, a Gauntlet brief with the board's settings open, goes a little lower instead of over your head.)
                let box = entity.visualBounds(relativeTo: entity)
                let half = box.max.y > box.min.y ? (box.max.y - box.min.y) / 2 : 0.2
                entity.position = SIMD3<Float>(0, min(0.115 + half, 0.37), -Layout.halfDepth - 0.04)
                entity.orientation = panelTurn
                entity.isEnabled = phase == .ready || phase == .results || paused
            case "tray":
                if let spot = armTrayPose {
                    // Up on your arm, under the cards.
                    entity.position = spot.position
                    entity.orientation = spot.orientation
                    entity.scale = SIMD3<Float>(repeating: spot.scale)
                } else {
                    entity.position = Layout.energyBar
                    entity.orientation = tilt
                    if entity.scale.x != 1 { entity.scale = .one }
                }
                entity.isEnabled = phase == .battle
            case "lab":
                // The Room Lab's buttons, standing off your left-hand edge, turned toward you.
                entity.position = SIMD3<Float>(-Layout.halfWidth - 0.13, 0.09, Layout.halfDepth - 0.08)
                entity.orientation = yawRotation(0.55) * simd_quatf(angle: -0.25, axis: SIMD3<Float>(1, 0, 0))
                entity.isEnabled = lab && phase == .battle && !paused
            default:
                break
            }
        }
    }
}

// MARK: - Hand state

/// The flick: a fingertip held on your thumb, then snapped off it.
struct FingerSnap {
    private var motion = MotionSampler()
    /// The fingertip is on the thumb.
    var loaded = false
    /// How long it's been held there (charging).
    var heldTime: Float = 0
    /// Seconds since it came off, while it can still turn into a snap.
    private(set) var sinceRelease: Float?
    private var releasedCharge: Float = 0

    /// Charged: harder, through shields, stunning where it lands.
    var isCharged: Bool { loaded && heldTime >= Tuning.flickChargeTime }
    /// Neither held nor just let go: nothing is coming of it.
    var isIdle: Bool { !loaded && sinceRelease == nil }

    /// One frame. `held`: on the thumb; `free`: clear of it (between the two, nothing changes).
    /// Returns the snap's velocity and charge (0...1) the moment the tip is faster than `threshold`.
    mutating func track(_ tip: SIMD3<Float>, held: Bool, free: Bool, at time: Double, dt: Float,
                        threshold: Float) -> (velocity: SIMD3<Float>, charge: Float)? {
        motion.add(tip, at: time)
        if held {
            if !loaded { heldTime = 0 }
            loaded = true
            heldTime += dt
            sinceRelease = nil
            return nil
        }
        if loaded && free {
            releasedCharge = min(heldTime / Tuning.flickChargeTime, 1)
            loaded = false
            heldTime = 0
            sinceRelease = 0
        }
        guard var since = sinceRelease else { return nil }
        since += dt
        sinceRelease = since > Tuning.snapWindow ? nil : since
        let velocity = motion.velocity(over: 0.05)
        guard simd_length(velocity) > threshold else { return nil }
        sinceRelease = nil
        return (velocity, releasedCharge)
    }

    /// Forgets the hold (the hand is lost, or busy with something else).
    mutating func cancel() {
        loaded = false
        heldTime = 0
        sinceRelease = nil
    }
}

/// Thumb and index finger closing on something, and opening again. What they close on has a size:
/// held by its sides, a shockbot keeps the fingertips a few centimetres apart. So what counts is the
/// movement, together by a good centimetre and later apart by nearly two, not one fixed gap.
struct Pinch {
    enum Change { case closed, opened }

    private(set) var isClosed = false
    private var gap: Float = 0
    /// The widest gap lately while open, the narrowest while closed. Both creep toward the gap as
    /// it is, so fingers that drift are neither closing nor letting go.
    private var widest: Float = 0
    private var narrowest: Float = 1

    /// Closed, but on their way apart.
    var isOpening: Bool { isClosed && gap > narrowest + 0.006 }

    /// One frame. Returns what just happened, if anything did.
    mutating func track(_ gap: Float, dt: Float) -> Change? {
        self.gap = gap
        if isClosed {
            narrowest = min(gap, narrowest + 0.01 * dt)
            guard gap > narrowest + 0.015 || gap > 0.06 else { return nil }
            isClosed = false
            widest = gap
            return .opened
        }
        widest = max(gap, widest - 0.03 * dt)
        guard gap < 0.012 || gap < 0.036 && widest - gap > 0.012 else { return nil }
        close(at: gap)
        return .closed
    }

    /// They're closed, whatever it looked like from here (the system saw a pinch).
    mutating func close(at gap: Float) {
        self.gap = gap
        isClosed = true
        narrowest = gap
    }
}

struct HandRuntime {
    /// The flick's finger.
    var middle = FingerSnap()
    /// Thumb and index finger (the slingshot): what they did this frame, when they last closed, and
    /// how the spot between them moves.
    var pinch = Pinch()
    var change: Pinch.Change?
    var closedAt: Double = -10
    var reach = MotionSampler()
    /// How the whole hand moves, whether it's being shaken, and how long crawlers still leave it alone.
    var palm = MotionSampler()
    var shake = Shake()
    var isShaken = false
    var rest: Float = 0
    /// It may be coming down on your table.
    var slam = Slam()
}
