import CoreGraphics

/// Things that happened during a simulation step. The engine only records them;
/// the scene drains the queue every frame and turns them into particles, sound and haptics.
enum GameEvent {
    case ballLaunched(type: BallType, origin: CGPoint, angle: CGFloat)
    /// `bounces` = wall/ceiling ricochets of this ball in its current flight, counting this one
    /// (1 = first). It's `Ball.wallBounces`, the count Tiro de Tabela (`bankShot`) scales on, up to 5.
    case wallBounce(CGPoint, bounces: Int)
    /// `combo` is the kill chain running when the hit lands (0 = no chain), captured per hit
    /// like `enemyKilled.combo`, so the scene never reads `engine.combo` while draining.
    case hit(enemyID: Int, position: CGPoint, damage: Double, critical: Bool, type: BallType, combo: Int)
    case dot(position: CGPoint, damage: Double, type: BallType)
    case shieldBlock(CGPoint)
    /// A ball hit a `shielded` enemy on its open side (not from below), at the impact point.
    /// `streak` counts open-side hits in a row, this one included (1 = first); a shield block resets it.
    case shieldBypassed(CGPoint, streak: Int)
    case chain(from: CGPoint, to: CGPoint, type: BallType)
    case explosion(position: CGPoint, radius: CGFloat, type: BallType)
    case freeze(CGPoint)
    /// `combo` is the chain length counting this kill (1 = first kill of a chain), captured
    /// when the enemy dies, so several kills in one step each carry their own value.
    case enemyKilled(position: CGPoint, kind: EnemyKind, elite: Bool, radius: CGFloat, experience: Int, combo: Int)
    /// `costLife` is false when the escape fell inside the grace window (or behind another
    /// escape in the same step): the ground still breaks and the combo resets, but no life is lost.
    case enemyEscaped(CGPoint, costLife: Bool)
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
    /// The boss appears above the arena and its entrance starts: for `entrance` seconds
    /// (`GameEngine.bossEntranceDuration`) it flies down to its hold height and can't hurt or be
    /// hurt. Progress is `GameEngine.bossEntranceProgress` (0…1); `.bossArrived` ends it.
    case bossSpawned(variant: BossVariant, entrance: Double)
    /// The entrance is over: the boss is at its hold height and the fight starts now.
    case bossArrived(CGPoint)
    case bossPhase(Int)
    case bossDefeated(CGPoint)
    /// The Hydra changed form (split apart, snakes loose, gathering, knotted back up).
    case hydraForm(HydraState.Form, CGPoint)
    /// A Hydra snake's lunge caught the hero.
    case hydraLunge(CGPoint)
    /// An alert goes up on the arena edge where a hidden Hydra snake is about to burst in.
    case hydraWarning(CGPoint)
    /// The snake bursts in through that edge point.
    case hydraStrike(CGPoint)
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
    /// A Gravitacional/Supernova vortex or the Singularidade opens.
    case vortexOpened(CGPoint, radius: CGFloat, ultimate: Bool)
    /// A vortex collapses (with a blast when it has one).
    case vortexCollapsed(CGPoint, radius: CGFloat, ultimate: Bool)
    /// A Mina sticks to an enemy or a wall.
    case mineStuck(CGPoint)
    /// Campo Criogênico freezes an enemy shot in the air.
    case bulletFrozen(CGPoint)
    /// Slabs fixed by Engenheiro or Muralha.
    case groundRepaired([Int])
    /// One of the evolved Mecha's arm cannons is wrecked (0 left, 1 right).
    case cannonDamaged(CGPoint)
    case cannonDestroyed(CGPoint, side: Int)
    /// A Seraph sword missed and stuck in the ground; then a ball took it.
    case swordStuck(CGPoint)
    case swordStolen(CGPoint)
    /// An elite's shield or mirror bounced a ball.
    case affixBlock(CGPoint)
    case affixReflect(CGPoint)
    /// Espelho turned a shot into a ball; the Muralha barrier stopped one.
    case mirrorReflect(CGPoint)
    case barrierBlock(CGPoint)
    /// Prisma splits on a wall.
    case prismSplit(CGPoint, type: BallType)
    /// A ricochet heated the ball: it will hurt the hero on the way back.
    case ballHeated(CGPoint)
    /// Eco doubled a launch.
    case echoShot(CGPoint)
    /// The boss's spell card starts (before the full-fury transformation).
    case spellCutIn
    /// The altar curse was sealed.
    case pactSealed
    case upgradeChosen
    case fusion(BallType)
    case gearEquipped(slot: HeroGearSlot, rarity: UpgradeRarity)
    case gearSetCompleted(UpgradeRarity)
    case gameOver
    case runStarted
}
