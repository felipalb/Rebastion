import CoreGraphics

/// Things that happened during a simulation step. The engine only records them;
/// the scene drains the queue every frame and turns them into particles, sound and haptics.
enum GameEvent {
    case ballLaunched(type: BallType, origin: CGPoint, angle: CGFloat)
    case wallBounce(CGPoint)
    case hit(enemyID: Int, position: CGPoint, damage: Double, critical: Bool, type: BallType)
    case dot(position: CGPoint, damage: Double, type: BallType)
    case shieldBlock(CGPoint)
    case chain(from: CGPoint, to: CGPoint, type: BallType)
    case explosion(position: CGPoint, radius: CGFloat, type: BallType)
    case freeze(CGPoint)
    case enemyKilled(position: CGPoint, kind: EnemyKind, elite: Bool, radius: CGFloat, experience: Int)
    case enemyEscaped(CGPoint)
    case enemyShot(CGPoint)
    case bulletBlocked(CGPoint)
    /// A trick shot forked or a mortar blew; `ring` is true for the mortar.
    case shotBurst(CGPoint, ring: Bool)
    case heroHurt(damage: Int, lethal: Bool)
    case heal
    case ultimate(UltimateKind, CGPoint)
    case pulseReady
    case targetLocked(enemyID: Int, position: CGPoint)
    case targetReleased
    case aimPointSet(CGPoint)
    case levelUp(Int)
    case comboMilestone(Int)
    case waveStarted(wave: Int, isBoss: Bool)
    case waveCleared
    case bossSpawned
    case bossPhase(Int)
    case bossDefeated(CGPoint)
    /// The Hydra changed form (split apart, snakes loose, gathering, knotted back up).
    case hydraForm(HydraState.Form, CGPoint)
    /// A Hydra snake hit the bottom of its strike.
    case hydraLunge(CGPoint)
    /// The Hydra's curtain volley; `gapX` is where the safe gap reaches the floor.
    case hydraWall(gapX: CGFloat)
    /// The first boss rears back for one of its final-phase charges.
    case bossCharge(CGPoint)
    /// A boss charge ends with the boss slamming down.
    case bossSlam(CGPoint)
    /// The Mecha or the Seraph starts its full-fury transformation.
    case bossTransform(CGPoint)
    /// The transformation is done: the evolved form (and its powers) is live.
    case bossEvolved(CGPoint)
    /// The evolved Mecha spins its arm cannons up before a barrage.
    case turretSpin(CGPoint)
    /// One cannonball leaves an arm cannon.
    case cannonShot(CGPoint)
    /// The evolved Seraph lets go of one of its swords.
    case swordThrown(CGPoint)
    /// A thrown sword stops aiming and darts at the hero.
    case swordDart(CGPoint)
    /// The evolved Seraph flips (or restores) the hero's left and right.
    case controlsInverted(Bool)
    /// The evolved Mecha jams (or frees) the ultimate's charge.
    case ultimateJammed(Bool)
    case upgradeChosen
    case fusion(BallType)
    case gearEquipped(slot: HeroGearSlot, rarity: UpgradeRarity)
    case gearSetCompleted(UpgradeRarity)
    case gameOver
    case runStarted
}
