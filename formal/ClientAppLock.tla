---- MODULE ClientAppLock ----
EXTENDS Naturals

CONSTANTS MaxGen

VARIABLES
    persistedEnabled,
    lockEnabled,
    locked,
    covered,
    scene,
    gen,
    timed,
    overdue,
    authKind,
    authGen,
    authIsAutomatic,
    pendingKind,
    pendingGen,
    automaticPrompts,
    interruptions,
    asking,
    settling,
    biometryAvailable,
    coldLaunchUnlocked,
    disabledWithoutFreshBiometry,
    unlockedWithStaleAuth

lockVars == <<persistedEnabled, lockEnabled, locked, gen>>
authVars == <<authKind, authGen, authIsAutomatic, pendingKind, pendingGen>>
promptVars == <<automaticPrompts, interruptions>>
coverVars == <<covered, asking, settling, timed, overdue>>
seenVars == <<coldLaunchUnlocked, disabledWithoutFreshBiometry, unlockedWithStaleAuth>>

vars == <<lockVars, authVars, promptVars, coverVars, seenVars, scene, biometryAvailable>>

Init ==
    /\ persistedEnabled \in BOOLEAN
    /\ lockEnabled = persistedEnabled
    /\ locked = persistedEnabled
    /\ covered = FALSE
    /\ scene = "active"
    /\ gen = 0
    /\ timed = FALSE
    /\ overdue = FALSE
    /\ authKind = "none"
    /\ authGen = 0
    /\ authIsAutomatic = FALSE
    /\ pendingKind = "none"
    /\ pendingGen = 0
    /\ automaticPrompts = 0
    /\ interruptions = 0
    /\ asking = "nothing"
    /\ settling = FALSE
    /\ biometryAvailable \in BOOLEAN
    /\ coldLaunchUnlocked = FALSE
    /\ disabledWithoutFreshBiometry = FALSE
    /\ unlockedWithStaleAuth = FALSE

StartAgain(enabled, firstScene) ==
    /\ lockEnabled' = enabled
    /\ locked' = enabled
    /\ covered' = (firstScene # "active")
    /\ scene' = firstScene
    /\ gen' = 0
    /\ timed' = FALSE
    /\ overdue' = FALSE
    /\ authKind' = "none"
    /\ authGen' = 0
    /\ authIsAutomatic' = FALSE
    /\ pendingKind' = "none"
    /\ pendingGen' = 0
    /\ automaticPrompts' = 0
    /\ interruptions' = 0
    /\ asking' = "nothing"
    /\ settling' = FALSE
    /\ UNCHANGED <<persistedEnabled, biometryAvailable, disabledWithoutFreshBiometry, unlockedWithStaleAuth>>

ColdLaunch ==
    /\ StartAgain(persistedEnabled, "active")
    /\ coldLaunchUnlocked' = (coldLaunchUnlocked \/ (persistedEnabled /\ ~locked'))

ColdLaunchWithClosedKeychain ==
    /\ StartAgain(TRUE, "inactive")
    /\ UNCHANGED coldLaunchUnlocked

ToggleBiometryAvailability ==
    /\ authKind = "none"
    /\ biometryAvailable' = ~biometryAvailable
    /\ UNCHANGED <<lockVars, authVars, promptVars, coverVars, seenVars, scene>>

CanStartCheck == scene = "active" /\ authKind = "none" /\ asking = "nothing"

BeginEnable ==
    /\ CanStartCheck
    /\ ~lockEnabled
    /\ biometryAvailable
    /\ authKind' = "enable"
    /\ authGen' = gen
    /\ authIsAutomatic' = FALSE
    /\ UNCHANGED <<lockVars, pendingKind, pendingGen, promptVars, coverVars, seenVars, scene, biometryAvailable>>

BeginUnlock ==
    /\ CanStartCheck
    /\ lockEnabled
    /\ locked
    /\ authKind' = "unlock"
    /\ authGen' = gen
    /\ authIsAutomatic' = FALSE
    /\ UNCHANGED <<lockVars, pendingKind, pendingGen, promptVars, coverVars, seenVars, scene, biometryAvailable>>

BeginAutomaticUnlock ==
    /\ CanStartCheck
    /\ lockEnabled
    /\ locked
    /\ automaticPrompts <= interruptions
    /\ automaticPrompts < 2
    /\ automaticPrompts' = automaticPrompts + 1
    /\ authKind' = "unlock"
    /\ authGen' = gen
    /\ authIsAutomatic' = TRUE
    /\ UNCHANGED <<lockVars, pendingKind, pendingGen, interruptions, coverVars, seenVars, scene, biometryAvailable>>

BeginDisable ==
    /\ CanStartCheck
    /\ lockEnabled
    /\ ~locked
    /\ biometryAvailable
    /\ authKind' = "disable"
    /\ authGen' = gen
    /\ authIsAutomatic' = FALSE
    /\ UNCHANGED <<lockVars, pendingKind, pendingGen, promptVars, coverVars, seenVars, scene, biometryAvailable>>

BeginMacCheck ==
    /\ CanStartCheck
    /\ ~locked
    /\ asking' = "macCheck"
    /\ UNCHANGED <<lockVars, authVars, promptVars, covered, settling, timed, overdue, seenVars, scene, biometryAvailable>>

BeginOwnQuestion ==
    /\ CanStartCheck
    /\ ~locked
    /\ asking' = "ownQuestion"
    /\ UNCHANGED <<lockVars, authVars, promptVars, covered, settling, timed, overdue, seenVars, scene, biometryAvailable>>

OpenPasswordField ==
    /\ CanStartCheck
    /\ ~locked
    /\ asking' = "passwordField"
    /\ UNCHANGED <<lockVars, authVars, promptVars, covered, settling, timed, overdue, seenVars, scene, biometryAvailable>>

ClosePasswordField ==
    /\ asking = "passwordField"
    /\ asking' = "nothing"
    /\ settling' = (settling \/ (scene = "inactive" /\ ~covered))
    /\ UNCHANGED <<lockVars, authVars, promptVars, covered, timed, overdue, seenVars, scene, biometryAvailable>>

EndMacCheck(isApproved) ==
    /\ asking = "macCheck"
    /\ asking' = "nothing"
    /\ settling' = (isApproved /\ scene = "inactive")
    /\ covered' = (covered \/ (scene # "active" /\ ~isApproved))
    /\ timed' = (scene = "inactive")
    /\ UNCHANGED <<lockVars, authVars, promptVars, overdue, seenVars, scene, biometryAvailable>>

EndOwnQuestion ==
    /\ asking = "ownQuestion"
    /\ asking' = "nothing"
    /\ settling' = (scene = "inactive" /\ ~covered)
    /\ timed' = (scene = "inactive")
    /\ UNCHANGED <<lockVars, authVars, promptVars, covered, overdue, seenVars, scene, biometryAvailable>>

SettledCover ==
    /\ settling
    /\ scene = "inactive"
    /\ settling' = FALSE
    /\ covered' = TRUE
    /\ UNCHANGED <<lockVars, authVars, promptVars, asking, timed, overdue, seenVars, scene, biometryAvailable>>

QuestionIsOpen ==
    /\ ~locked
    /\ \/ asking \in {"macCheck", "ownQuestion"}
       \/ (authKind \in {"enable", "disable"} /\ authGen = gen)

StaysSharp == QuestionIsOpen \/ (~locked /\ asking = "passwordField")

SceneWillDeactivate ==
    /\ scene = "active"
    /\ scene' = "inactive"
    /\ covered' = ~StaysSharp
    /\ timed' = ~QuestionIsOpen
    /\ overdue' = FALSE
    /\ UNCHANGED <<lockVars, authVars, promptVars, asking, settling, seenVars, biometryAvailable>>

TimePassesWhileInactive ==
    /\ scene = "inactive"
    /\ timed
    /\ overdue' = TRUE
    /\ covered' = (covered \/ settling)
    /\ settling' = FALSE
    /\ pendingKind' = IF pendingKind = "unlock" THEN pendingKind ELSE "none"
    /\ pendingGen' = IF pendingKind = "unlock" THEN pendingGen ELSE 0
    /\ UNCHANGED <<lockVars, authKind, authGen, authIsAutomatic, promptVars, asking, timed, seenVars, scene, biometryAvailable>>

SettingMatchExpires ==
    /\ pendingKind \in {"enable", "disable"}
    /\ pendingKind' = "none"
    /\ pendingGen' = 0
    /\ UNCHANGED <<lockVars, authKind, authGen, authIsAutomatic, promptVars, coverVars, seenVars, scene, biometryAvailable>>

SceneDidEnterBackground ==
    /\ scene # "background"
    /\ gen < MaxGen
    /\ scene' = "background"
    /\ covered' = TRUE
    /\ timed' = FALSE
    /\ overdue' = FALSE
    /\ settling' = FALSE
    /\ asking' = IF asking = "ownQuestion" THEN asking ELSE "nothing"
    /\ locked' = lockEnabled
    /\ gen' = gen + 1
    /\ pendingKind' = "none"
    /\ pendingGen' = 0
    /\ automaticPrompts' = 0
    /\ interruptions' = 0
    /\ UNCHANGED <<persistedEnabled, lockEnabled, authKind, authGen, authIsAutomatic, seenVars, biometryAvailable>>

ForgetAway ==
    /\ covered' = FALSE
    /\ timed' = FALSE
    /\ overdue' = FALSE
    /\ settling' = FALSE
    /\ pendingKind' = "none"
    /\ pendingGen' = 0

SceneDidBecomeActive ==
    /\ scene # "active"
    /\ scene' = "active"
    /\ ForgetAway
    /\ UNCHANGED <<authKind, authGen, authIsAutomatic, biometryAvailable, coldLaunchUnlocked>>
    /\ asking' = IF asking = "passwordField" /\ overdue THEN "nothing" ELSE asking
    /\ IF locked /\ ~persistedEnabled THEN
        /\ lockEnabled' = FALSE
        /\ locked' = FALSE
        /\ UNCHANGED <<persistedEnabled, gen, promptVars, disabledWithoutFreshBiometry, unlockedWithStaleAuth>>
       ELSE IF pendingKind = "unlock" /\ ~overdue THEN
        /\ locked' = FALSE
        /\ unlockedWithStaleAuth' = (unlockedWithStaleAuth \/ pendingGen # gen)
        /\ UNCHANGED <<persistedEnabled, lockEnabled, gen, promptVars, disabledWithoutFreshBiometry>>
       ELSE IF pendingKind = "disable" THEN
        /\ persistedEnabled' = FALSE
        /\ lockEnabled' = FALSE
        /\ locked' = FALSE
        /\ disabledWithoutFreshBiometry' = (disabledWithoutFreshBiometry \/ pendingGen # gen)
        /\ UNCHANGED <<gen, promptVars, unlockedWithStaleAuth>>
       ELSE IF pendingKind = "enable" THEN
        /\ persistedEnabled' = TRUE
        /\ lockEnabled' = TRUE
        /\ UNCHANGED <<locked, gen, promptVars, disabledWithoutFreshBiometry, unlockedWithStaleAuth>>
       ELSE IF lockEnabled /\ ~locked /\ overdue THEN
        /\ gen < MaxGen
        /\ locked' = TRUE
        /\ gen' = gen + 1
        /\ automaticPrompts' = 0
        /\ interruptions' = 0
        /\ UNCHANGED <<persistedEnabled, lockEnabled, disabledWithoutFreshBiometry, unlockedWithStaleAuth>>
       ELSE
        UNCHANGED <<lockVars, promptVars, disabledWithoutFreshBiometry, unlockedWithStaleAuth>>

EndAuth ==
    /\ authKind' = "none"
    /\ authGen' = 0
    /\ authIsAutomatic' = FALSE

FinishWithMatch ==
    /\ authKind # "none"
    /\ EndAuth
    /\ UNCHANGED <<promptVars, covered, asking, scene, biometryAvailable, coldLaunchUnlocked>>
    /\ IF authGen # gen \/ scene = "background" THEN
        UNCHANGED <<lockVars, pendingKind, pendingGen, settling, timed, overdue, disabledWithoutFreshBiometry, unlockedWithStaleAuth>>
       ELSE IF scene = "inactive" THEN
        /\ pendingKind' = authKind
        /\ pendingGen' = authGen
        /\ settling' = (settling \/ ~covered)
        /\ timed' = TRUE
        /\ overdue' = FALSE
        /\ UNCHANGED <<lockVars, disabledWithoutFreshBiometry, unlockedWithStaleAuth>>
       ELSE
        /\ UNCHANGED <<settling, timed, overdue>>
        /\ UNCHANGED <<pendingKind, pendingGen, gen, disabledWithoutFreshBiometry, unlockedWithStaleAuth>>
        /\ CASE authKind = "unlock" -> locked' = FALSE /\ UNCHANGED <<persistedEnabled, lockEnabled>>
             [] authKind = "disable" -> locked' = FALSE /\ persistedEnabled' = FALSE /\ lockEnabled' = FALSE
             [] authKind = "enable" -> persistedEnabled' = TRUE /\ lockEnabled' = TRUE /\ UNCHANGED locked

FinishWithNoMatch ==
    /\ authKind # "none"
    /\ EndAuth
    /\ covered' = (covered \/ (scene # "active" /\ authKind # "unlock"))
    /\ timed' = (scene = "inactive")
    /\ UNCHANGED <<lockVars, pendingKind, pendingGen, promptVars, asking, settling, overdue, seenVars, scene, biometryAvailable>>

FinishInterrupted ==
    /\ authKind # "none"
    /\ EndAuth
    /\ covered' = (covered \/ (scene # "active" /\ authKind # "unlock"))
    /\ interruptions' = IF authIsAutomatic /\ authGen = gen THEN interruptions + 1 ELSE interruptions
    /\ timed' = (scene = "inactive")
    /\ UNCHANGED <<lockVars, pendingKind, pendingGen, automaticPrompts, asking, settling, overdue, seenVars, scene, biometryAvailable>>

Next ==
    \/ ColdLaunch
    \/ ColdLaunchWithClosedKeychain
    \/ ToggleBiometryAvailability
    \/ BeginEnable
    \/ BeginUnlock
    \/ BeginAutomaticUnlock
    \/ BeginDisable
    \/ BeginMacCheck
    \/ BeginOwnQuestion
    \/ OpenPasswordField
    \/ ClosePasswordField
    \/ \E isApproved \in BOOLEAN : EndMacCheck(isApproved)
    \/ EndOwnQuestion
    \/ SettledCover
    \/ SceneWillDeactivate
    \/ TimePassesWhileInactive
    \/ SettingMatchExpires
    \/ SceneDidEnterBackground
    \/ SceneDidBecomeActive
    \/ FinishWithMatch
    \/ FinishWithNoMatch
    \/ FinishInterrupted
    \/ UNCHANGED vars

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ persistedEnabled \in BOOLEAN
    /\ lockEnabled \in BOOLEAN
    /\ locked \in BOOLEAN
    /\ covered \in BOOLEAN
    /\ scene \in {"active", "inactive", "background"}
    /\ gen \in 0..MaxGen
    /\ timed \in BOOLEAN
    /\ overdue \in BOOLEAN
    /\ authKind \in {"none", "unlock", "enable", "disable"}
    /\ authGen \in 0..MaxGen
    /\ authIsAutomatic \in BOOLEAN
    /\ pendingKind \in {"none", "unlock", "enable", "disable"}
    /\ pendingGen \in 0..MaxGen
    /\ automaticPrompts \in 0..2
    /\ interruptions \in 0..2
    /\ asking \in {"nothing", "macCheck", "ownQuestion", "passwordField"}
    /\ settling \in BOOLEAN
    /\ biometryAvailable \in BOOLEAN
    /\ coldLaunchUnlocked \in BOOLEAN
    /\ disabledWithoutFreshBiometry \in BOOLEAN
    /\ unlockedWithStaleAuth \in BOOLEAN

ColdLaunchStartsLocked == ~coldLaunchUnlocked

NoDisableWithoutFreshBiometry == ~disabledWithoutFreshBiometry

NoStaleAuthAfterBackground == ~unlockedWithStaleAuth

AwayIsCoveredUnlessAPromptIsOpen ==
    /\ scene = "background" => covered
    /\ scene = "inactive" => (covered \/ StaysSharp \/ settling)

BackgroundIsLocked == (lockEnabled /\ scene = "background") => locked

AtMostOneAutomaticPromptForEachLock ==
    automaticPrompts <= interruptions + 1

PreferenceMatchesLockState ==
    /\ locked => lockEnabled
    /\ persistedEnabled => lockEnabled

PendingActionValid ==
    pendingKind # "none" => (scene = "inactive" /\ pendingGen = gen)

ALongInactiveMomentLocks ==
    [][(overdue /\ scene = "inactive" /\ scene' = "active" /\ lockEnabled /\ persistedEnabled
        /\ ~ColdLaunch) => locked']_vars

TheClockRunsUnlessAQuestionIsOpen ==
    (scene = "inactive" /\ ~locked) => (timed \/ QuestionIsOpen)

AnInterruptionKeepsTheLockOpen ==
    [][(scene = "active" /\ scene' = "inactive" /\ ~ColdLaunchWithClosedKeychain)
        => (locked' = locked /\ gen' = gen)]_vars

====
