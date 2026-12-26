---- MODULE ClientAppLock ----
EXTENDS Naturals

CONSTANTS MaxGen

VARIABLES
    persistedEnabled,
    lockEnabled,
    locked,
    blanked,
    scene,
    gen,
    authKind,
    authGen,
    consumedPromptDeactivation,
    pendingKind,
    pendingGen,
    biometryAvailable,
    coldLaunchUnlocked,
    disabledWithoutFreshBiometry,
    unlockedWithStaleAuth,
    secondDeactivationUnfenced,
    promptOpen,
    promptDeactivated

lockVars == <<
    persistedEnabled,
    lockEnabled,
    locked,
    blanked,
    scene,
    gen,
    authKind,
    authGen,
    consumedPromptDeactivation,
    pendingKind,
    pendingGen,
    biometryAvailable,
    coldLaunchUnlocked,
    disabledWithoutFreshBiometry,
    unlockedWithStaleAuth,
    secondDeactivationUnfenced
>>

promptVars == <<promptOpen, promptDeactivated>>

vars == <<lockVars, promptVars>>

Init ==
    /\ persistedEnabled \in BOOLEAN
    /\ lockEnabled = persistedEnabled
    /\ locked = persistedEnabled
    /\ blanked = persistedEnabled
    /\ scene = "active"
    /\ gen = 0
    /\ authKind = "none"
    /\ authGen = 0
    /\ consumedPromptDeactivation = FALSE
    /\ pendingKind = "none"
    /\ pendingGen = 0
    /\ biometryAvailable \in BOOLEAN
    /\ coldLaunchUnlocked = FALSE
    /\ disabledWithoutFreshBiometry = FALSE
    /\ unlockedWithStaleAuth = FALSE
    /\ secondDeactivationUnfenced = FALSE
    /\ promptOpen = FALSE
    /\ promptDeactivated = FALSE

ColdLaunch ==
    /\ lockEnabled' = persistedEnabled
    /\ locked' = persistedEnabled
    /\ blanked' = persistedEnabled
    /\ scene' = "active"
    /\ gen' = 0
    /\ authKind' = "none"
    /\ authGen' = 0
    /\ consumedPromptDeactivation' = FALSE
    /\ pendingKind' = "none"
    /\ pendingGen' = 0
    /\ coldLaunchUnlocked' = (coldLaunchUnlocked \/ (persistedEnabled /\ (~locked' \/ ~blanked')))
    /\ UNCHANGED <<
        persistedEnabled, biometryAvailable, disabledWithoutFreshBiometry,
        unlockedWithStaleAuth, secondDeactivationUnfenced
       >>

ColdLaunchWithClosedKeychain ==
    /\ lockEnabled' = TRUE
    /\ locked' = TRUE
    /\ blanked' = TRUE
    /\ scene' = "inactive"
    /\ gen' = 0
    /\ authKind' = "none"
    /\ authGen' = 0
    /\ consumedPromptDeactivation' = FALSE
    /\ pendingKind' = "none"
    /\ pendingGen' = 0
    /\ UNCHANGED <<
        persistedEnabled, biometryAvailable, coldLaunchUnlocked, disabledWithoutFreshBiometry,
        unlockedWithStaleAuth, secondDeactivationUnfenced
       >>

ToggleBiometryAvailability ==
    /\ authKind = "none"
    /\ biometryAvailable' = ~biometryAvailable
    /\ UNCHANGED <<
        persistedEnabled, lockEnabled, locked, blanked, scene, gen,
        authKind, authGen, consumedPromptDeactivation, pendingKind, pendingGen,
        coldLaunchUnlocked, disabledWithoutFreshBiometry, unlockedWithStaleAuth,
        secondDeactivationUnfenced
       >>

EnableLock ==
    /\ ~locked
    /\ scene = "active"
    /\ authKind = "none"
    /\ ~lockEnabled
    /\ biometryAvailable
    /\ lockEnabled' = TRUE
    /\ persistedEnabled' = TRUE
    /\ UNCHANGED <<
        locked, blanked, scene, gen, authKind, authGen, consumedPromptDeactivation,
        pendingKind, pendingGen, biometryAvailable, coldLaunchUnlocked,
        disabledWithoutFreshBiometry, unlockedWithStaleAuth, secondDeactivationUnfenced
       >>

BeginUnlock ==
    /\ lockEnabled
    /\ locked
    /\ authKind = "none"
    /\ scene = "active"
    /\ authKind' = "unlock"
    /\ authGen' = gen
    /\ consumedPromptDeactivation' = FALSE
    /\ UNCHANGED <<
        persistedEnabled, lockEnabled, locked, blanked, scene, gen,
        pendingKind, pendingGen, biometryAvailable, coldLaunchUnlocked,
        disabledWithoutFreshBiometry, unlockedWithStaleAuth, secondDeactivationUnfenced
       >>

BeginDisableLock ==
    /\ lockEnabled
    /\ ~locked
    /\ authKind = "none"
    /\ scene = "active"
    /\ biometryAvailable
    /\ authKind' = "disable"
    /\ authGen' = gen
    /\ consumedPromptDeactivation' = FALSE
    /\ UNCHANGED <<
        persistedEnabled, lockEnabled, locked, blanked, scene, gen,
        pendingKind, pendingGen, biometryAvailable, coldLaunchUnlocked,
        disabledWithoutFreshBiometry, unlockedWithStaleAuth, secondDeactivationUnfenced
       >>

SceneWillDeactivate ==
    /\ scene # "background"
    /\ IF ~lockEnabled THEN
        /\ scene' = "inactive"
        /\ UNCHANGED <<
            persistedEnabled, lockEnabled, locked, blanked, gen,
            authKind, authGen, consumedPromptDeactivation, pendingKind, pendingGen,
            biometryAvailable, coldLaunchUnlocked, disabledWithoutFreshBiometry,
            unlockedWithStaleAuth, secondDeactivationUnfenced
           >>
       ELSE IF scene = "active" /\ authKind # "none" /\ ~consumedPromptDeactivation THEN
        /\ scene' = "inactive"
        /\ locked' = TRUE
        /\ blanked' = TRUE
        /\ consumedPromptDeactivation' = TRUE
        /\ secondDeactivationUnfenced' = (secondDeactivationUnfenced \/ consumedPromptDeactivation)
        /\ UNCHANGED <<
            persistedEnabled, lockEnabled, gen, authKind, authGen,
            pendingKind, pendingGen, biometryAvailable, coldLaunchUnlocked,
            disabledWithoutFreshBiometry, unlockedWithStaleAuth
           >>
       ELSE IF scene = "active" THEN
        /\ gen < MaxGen
        /\ scene' = "inactive"
        /\ locked' = TRUE
        /\ blanked' = TRUE
        /\ gen' = gen + 1
        /\ pendingKind' = "none"
        /\ pendingGen' = 0
        /\ UNCHANGED <<
            persistedEnabled, lockEnabled, authKind, authGen, consumedPromptDeactivation,
            biometryAvailable, coldLaunchUnlocked, disabledWithoutFreshBiometry,
            unlockedWithStaleAuth, secondDeactivationUnfenced
           >>
       ELSE
        /\ scene' = "inactive"
        /\ locked' = TRUE
        /\ blanked' = TRUE
        /\ UNCHANGED <<
            persistedEnabled, lockEnabled, gen, authKind, authGen, consumedPromptDeactivation,
            pendingKind, pendingGen, biometryAvailable, coldLaunchUnlocked,
            disabledWithoutFreshBiometry, unlockedWithStaleAuth, secondDeactivationUnfenced
           >>

SceneDidEnterBackground ==
    /\ IF ~lockEnabled THEN
        /\ scene' = "background"
        /\ UNCHANGED <<
            persistedEnabled, lockEnabled, locked, blanked, gen,
            authKind, authGen, consumedPromptDeactivation, pendingKind, pendingGen,
            biometryAvailable, coldLaunchUnlocked, disabledWithoutFreshBiometry,
            unlockedWithStaleAuth, secondDeactivationUnfenced
           >>
       ELSE
        /\ gen < MaxGen
        /\ scene' = "background"
        /\ locked' = TRUE
        /\ blanked' = TRUE
        /\ gen' = gen + 1
        /\ pendingKind' = "none"
        /\ pendingGen' = 0
        /\ UNCHANGED <<
            persistedEnabled, lockEnabled, authKind, authGen, consumedPromptDeactivation,
            biometryAvailable, coldLaunchUnlocked, disabledWithoutFreshBiometry,
            unlockedWithStaleAuth, secondDeactivationUnfenced
           >>

SceneDidBecomeActive ==
    /\ scene # "active"
    /\ scene' = "active"
    /\ IF ~lockEnabled \/ ~persistedEnabled THEN
        /\ lockEnabled' = FALSE
        /\ locked' = FALSE
        /\ blanked' = FALSE
        /\ pendingKind' = "none"
        /\ pendingGen' = 0
        /\ UNCHANGED <<
            persistedEnabled, gen, authKind, authGen, consumedPromptDeactivation,
            biometryAvailable, coldLaunchUnlocked, disabledWithoutFreshBiometry,
            unlockedWithStaleAuth, secondDeactivationUnfenced
           >>
       ELSE IF pendingKind = "unlock" /\ pendingGen = gen THEN
        /\ locked' = FALSE
        /\ blanked' = FALSE
        /\ pendingKind' = "none"
        /\ pendingGen' = 0
        /\ unlockedWithStaleAuth' = (
            unlockedWithStaleAuth \/ ~(pendingKind = "unlock" /\ pendingGen = gen)
           )
        /\ UNCHANGED <<
            persistedEnabled, lockEnabled, gen, authKind, authGen, consumedPromptDeactivation,
            biometryAvailable, coldLaunchUnlocked, disabledWithoutFreshBiometry,
            secondDeactivationUnfenced
           >>
       ELSE IF pendingKind = "disable" /\ pendingGen = gen THEN
        /\ lockEnabled' = FALSE
        /\ persistedEnabled' = FALSE
        /\ locked' = FALSE
        /\ blanked' = FALSE
        /\ pendingKind' = "none"
        /\ pendingGen' = 0
        /\ disabledWithoutFreshBiometry' = (
            disabledWithoutFreshBiometry \/ ~(pendingKind = "disable" /\ pendingGen = gen)
           )
        /\ UNCHANGED <<
            gen, authKind, authGen, consumedPromptDeactivation, biometryAvailable,
            coldLaunchUnlocked, unlockedWithStaleAuth, secondDeactivationUnfenced
           >>
       ELSE
        /\ UNCHANGED <<
            persistedEnabled, lockEnabled, locked, blanked, gen, authKind, authGen,
            consumedPromptDeactivation, pendingKind, pendingGen, biometryAvailable,
            coldLaunchUnlocked, disabledWithoutFreshBiometry, unlockedWithStaleAuth,
            secondDeactivationUnfenced
           >>

FinishUnlockSuccess ==
    /\ authKind = "unlock"
    /\ authKind' = "none"
    /\ authGen' = 0
    /\ consumedPromptDeactivation' = FALSE
    /\ LET staleUnlock == ~lockEnabled \/ authGen # gen \/ scene = "background"
       IN IF staleUnlock THEN
           /\ locked' = lockEnabled
           /\ blanked' = lockEnabled
           /\ UNCHANGED <<
               persistedEnabled, lockEnabled, scene, gen, pendingKind, pendingGen,
               biometryAvailable, coldLaunchUnlocked, disabledWithoutFreshBiometry,
               unlockedWithStaleAuth, secondDeactivationUnfenced
              >>
          ELSE IF scene = "active" THEN
           /\ locked' = FALSE
           /\ blanked' = FALSE
           /\ pendingKind' = "none"
           /\ pendingGen' = 0
           /\ unlockedWithStaleAuth' = (unlockedWithStaleAuth \/ authGen # gen \/ scene = "background")
           /\ UNCHANGED <<
               persistedEnabled, lockEnabled, scene, gen, biometryAvailable,
               coldLaunchUnlocked, disabledWithoutFreshBiometry, secondDeactivationUnfenced
              >>
          ELSE
           /\ pendingKind' = "unlock"
           /\ pendingGen' = authGen
           /\ locked' = TRUE
           /\ blanked' = TRUE
           /\ UNCHANGED <<
               persistedEnabled, lockEnabled, scene, gen, biometryAvailable,
               coldLaunchUnlocked, disabledWithoutFreshBiometry, unlockedWithStaleAuth,
               secondDeactivationUnfenced
              >>

FinishUnlockFail ==
    /\ authKind = "unlock"
    /\ authKind' = "none"
    /\ authGen' = 0
    /\ consumedPromptDeactivation' = FALSE
    /\ locked' = lockEnabled
    /\ blanked' = lockEnabled
    /\ UNCHANGED <<
        persistedEnabled, lockEnabled, scene, gen, pendingKind, pendingGen,
        biometryAvailable, coldLaunchUnlocked, disabledWithoutFreshBiometry,
        unlockedWithStaleAuth, secondDeactivationUnfenced
       >>

FinishDisableSuccess ==
    /\ authKind = "disable"
    /\ authKind' = "none"
    /\ authGen' = 0
    /\ consumedPromptDeactivation' = FALSE
    /\ LET staleDisable == ~lockEnabled \/ authGen # gen \/ scene = "background"
       IN IF staleDisable THEN
           /\ locked' = lockEnabled
           /\ blanked' = lockEnabled
           /\ UNCHANGED <<
               persistedEnabled, lockEnabled, scene, gen, pendingKind, pendingGen,
               biometryAvailable, coldLaunchUnlocked, disabledWithoutFreshBiometry,
               unlockedWithStaleAuth, secondDeactivationUnfenced
              >>
          ELSE IF scene = "active" THEN
           /\ lockEnabled' = FALSE
           /\ persistedEnabled' = FALSE
           /\ locked' = FALSE
           /\ blanked' = FALSE
           /\ pendingKind' = "none"
           /\ pendingGen' = 0
           /\ disabledWithoutFreshBiometry' = (
               disabledWithoutFreshBiometry \/ authKind # "disable"
              )
           /\ unlockedWithStaleAuth' = (unlockedWithStaleAuth \/ authGen # gen \/ scene = "background")
           /\ UNCHANGED <<
               scene, gen, biometryAvailable, coldLaunchUnlocked, secondDeactivationUnfenced
              >>
          ELSE
           /\ pendingKind' = "disable"
           /\ pendingGen' = authGen
           /\ locked' = TRUE
           /\ blanked' = TRUE
           /\ UNCHANGED <<
               persistedEnabled, lockEnabled, scene, gen, biometryAvailable,
               coldLaunchUnlocked, disabledWithoutFreshBiometry, unlockedWithStaleAuth,
               secondDeactivationUnfenced
              >>

FinishDisableFail ==
    /\ authKind = "disable"
    /\ authKind' = "none"
    /\ authGen' = 0
    /\ consumedPromptDeactivation' = FALSE
    /\ lockEnabled' = lockEnabled
    /\ persistedEnabled' = persistedEnabled
    /\ disabledWithoutFreshBiometry' = (disabledWithoutFreshBiometry \/ (lockEnabled /\ (~lockEnabled' \/ ~persistedEnabled')))
    /\ IF scene # "active" /\ lockEnabled THEN
        /\ locked' = TRUE
        /\ blanked' = TRUE
       ELSE
        /\ UNCHANGED <<locked, blanked>>
    /\ UNCHANGED <<
        scene, gen, pendingKind, pendingGen, biometryAvailable,
        coldLaunchUnlocked, unlockedWithStaleAuth, secondDeactivationUnfenced
       >>

BeginMacUnlockPrompt ==
    /\ lockEnabled
    /\ ~locked
    /\ scene = "active"
    /\ authKind = "none"
    /\ ~promptOpen
    /\ promptOpen' = TRUE
    /\ promptDeactivated' = FALSE
    /\ UNCHANGED lockVars

PromptDeactivatesScene ==
    /\ promptOpen
    /\ ~promptDeactivated
    /\ lockEnabled
    /\ ~locked
    /\ scene = "active"
    /\ scene' = "inactive"
    /\ promptDeactivated' = TRUE
    /\ UNCHANGED <<
        persistedEnabled, lockEnabled, locked, blanked, gen, authKind, authGen,
        consumedPromptDeactivation, pendingKind, pendingGen, biometryAvailable,
        coldLaunchUnlocked, disabledWithoutFreshBiometry, unlockedWithStaleAuth,
        secondDeactivationUnfenced, promptOpen
       >>

EndMacUnlockPrompt(ownerApproved) ==
    /\ promptOpen
    /\ promptOpen' = FALSE
    /\ promptDeactivated' = FALSE
    /\ IF scene = "active" \/ ~lockEnabled THEN
        /\ UNCHANGED lockVars
       ELSE
        /\ gen < MaxGen
        /\ locked' = TRUE
        /\ blanked' = TRUE
        /\ gen' = gen + 1
        /\ pendingKind' = IF ownerApproved THEN "unlock" ELSE "none"
        /\ pendingGen' = IF ownerApproved THEN gen + 1 ELSE 0
        /\ UNCHANGED <<
            persistedEnabled, lockEnabled, scene, authKind, authGen,
            consumedPromptDeactivation, biometryAvailable, coldLaunchUnlocked,
            disabledWithoutFreshBiometry, unlockedWithStaleAuth, secondDeactivationUnfenced
           >>

LockSceneEndsPrompt ==
    /\ \/ ColdLaunch
       \/ ColdLaunchWithClosedKeychain
       \/ SceneDidEnterBackground
       \/ /\ SceneWillDeactivate
          /\ ~(promptOpen /\ ~locked /\ (scene = "inactive" \/ ~promptDeactivated))
    /\ promptOpen' = FALSE
    /\ promptDeactivated' = FALSE

LockStepKeepsPrompt ==
    /\ \/ ToggleBiometryAvailability
       \/ EnableLock
       \/ BeginUnlock
       \/ BeginDisableLock
       \/ SceneDidBecomeActive
       \/ FinishUnlockSuccess
       \/ FinishUnlockFail
       \/ FinishDisableSuccess
       \/ FinishDisableFail
    /\ UNCHANGED promptVars

Next ==
    \/ LockSceneEndsPrompt
    \/ LockStepKeepsPrompt
    \/ BeginMacUnlockPrompt
    \/ PromptDeactivatesScene
    \/ \E ownerApproved \in BOOLEAN : EndMacUnlockPrompt(ownerApproved)
    \/ UNCHANGED vars

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ persistedEnabled \in BOOLEAN
    /\ lockEnabled \in BOOLEAN
    /\ locked \in BOOLEAN
    /\ blanked \in BOOLEAN
    /\ scene \in {"active", "inactive", "background"}
    /\ gen \in 0..MaxGen
    /\ authKind \in {"none", "unlock", "disable"}
    /\ authGen \in 0..MaxGen
    /\ consumedPromptDeactivation \in BOOLEAN
    /\ pendingKind \in {"none", "unlock", "disable"}
    /\ pendingGen \in 0..MaxGen
    /\ biometryAvailable \in BOOLEAN
    /\ coldLaunchUnlocked \in BOOLEAN
    /\ disabledWithoutFreshBiometry \in BOOLEAN
    /\ unlockedWithStaleAuth \in BOOLEAN
    /\ secondDeactivationUnfenced \in BOOLEAN
    /\ promptOpen \in BOOLEAN
    /\ promptDeactivated \in BOOLEAN

ColdLaunchStartsLocked == ~coldLaunchUnlocked

NoDisableWithoutFreshBiometry == ~disabledWithoutFreshBiometry

NoStaleAuthAfterBackground == ~unlockedWithStaleAuth

SecondDeactivationInvalidatesAuth == ~secondDeactivationUnfenced

LockAndBlankConsistent ==
    /\ locked = blanked
    /\ (locked => lockEnabled)

InactiveIsLockedUnlessAPromptIsOpen ==
    (lockEnabled /\ scene # "active" /\ ~promptOpen) => (locked /\ blanked)

PreferenceMatchesLockState ==
    /\ persistedEnabled => lockEnabled
    /\ scene = "active" => lockEnabled = persistedEnabled

PendingActionValid ==
    pendingKind # "none" => (lockEnabled /\ locked /\ blanked /\ scene = "inactive" /\ pendingGen = gen)

====
