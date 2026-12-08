------------------- MODULE ToolbarHoldAndShortcutSafety -------------------
EXTENDS Integers, FiniteSets

(*
 * Finite safety model for Vetro B15/S3:
 * 1) Toolbar hold-key lifecycle (ToolbarKeyHoldEngine + PhysicalKeyboardForwarder +
 *    WorkspaceStore+Toolbar):
 *    - Blocked sessions (disconnected, View-Only, unfocused, Privacy Locked, or
 *      not ready SurfaceToken) emit zero hold events and leave zero stuck modifiers.
 *    - Held modifiers emit real key-down on threshold and release on last key lift,
 *      blur, View-Only, Privacy Lock, disconnect, surface reset, or config change.
 *    - Held system actions and shortcuts fire at most once per hold.
 * 2) Client first-run Gesture Guide and manual Gesture List:
 *    - First connected session opens the first-run guide unless dismissed or locked.
 *    - Dismissing the first-run guide persists across later sessions so it stays
 *      hidden while the manual gesture list can still open and close.
 *    - Privacy Lock closes any open sheet without marking the first-run guide dismissed.
 * 3) Host macOS gesture shortcut check (HostGestureShortcutChecker +
 *    HostSessionController+GestureShortcuts):
 *    - Checking com.apple.symbolichotkeys on Settings open, Session start, or manual
 *      recheck reports matching, disabled, remapped, or failed read deterministically.
 *    - Off, remapped, or unreadable shortcuts never silently report allMatching.
 *    - A dismissed warning stays reopenable from Host UI and resets when the check
 *      result changes or returns to allMatching.
 *)

Keys == {"k1", "k2"}
HoldConfigs == {"none", "modCmd", "action"}
TouchPhases == {"idle", "down", "triggered"}
GuideSheets == {"closed", "firstRun", "manualList"}
MacShortcutStates == {"matching", "disabled", "remapped", "unreadable"}
CheckResults == {"unchecked", "allMatching", "warningDisabled", "warningRemapped", "failed"}

ExpectedCheckResult(state) ==
    IF state = "matching" THEN "allMatching"
    ELSE IF state = "disabled" THEN "warningDisabled"
    ELSE IF state = "remapped" THEN "warningRemapped"
    ELSE "failed"

HasAlert(result) ==
    result \in {"warningDisabled", "warningRemapped", "failed"}

VARIABLES
    keyConfig,
    sessionConnected,
    viewOnly,
    focused,
    privacyLocked,
    surfaceReady,
    touchPhase,
    actionFireCount,
    hostHeldCmd,
    emittedWhileBlocked,
    guideDismissed,
    guideSheet,
    macShortcutState,
    lastCheckedMacState,
    hostCheckResult,
    warningDismissed

vars == <<
    keyConfig,
    sessionConnected,
    viewOnly,
    focused,
    privacyLocked,
    surfaceReady,
    touchPhase,
    actionFireCount,
    hostHeldCmd,
    emittedWhileBlocked,
    guideDismissed,
    guideSheet,
    macShortcutState,
    lastCheckedMacState,
    hostCheckResult,
    warningDismissed
>>

InputAllowed ==
    /\ sessionConnected
    /\ ~viewOnly
    /\ focused
    /\ ~privacyLocked
    /\ surfaceReady

AnyKeyHoldingCmd(phases, cfg) ==
    \E k \in Keys : phases[k] = "triggered" /\ cfg[k] = "modCmd"

ClearAllHolds ==
    /\ touchPhase' = [k \in Keys |-> "idle"]
    /\ actionFireCount' = [k \in Keys |-> 0]
    /\ hostHeldCmd' = FALSE

PerformHostShortcutCheck ==
    LET nextResult == ExpectedCheckResult(macShortcutState)
    IN /\ lastCheckedMacState' = macShortcutState
       /\ hostCheckResult' = nextResult
       /\ warningDismissed' =
            IF ~HasAlert(nextResult) \/ nextResult # hostCheckResult
            THEN FALSE
            ELSE warningDismissed

TypeOK ==
    /\ keyConfig \in [Keys -> HoldConfigs]
    /\ sessionConnected \in BOOLEAN
    /\ viewOnly \in BOOLEAN
    /\ focused \in BOOLEAN
    /\ privacyLocked \in BOOLEAN
    /\ surfaceReady \in BOOLEAN
    /\ touchPhase \in [Keys -> TouchPhases]
    /\ actionFireCount \in [Keys -> 0..2]
    /\ hostHeldCmd \in BOOLEAN
    /\ emittedWhileBlocked \in BOOLEAN
    /\ guideDismissed \in BOOLEAN
    /\ guideSheet \in GuideSheets
    /\ macShortcutState \in MacShortcutStates
    /\ lastCheckedMacState \in MacShortcutStates
    /\ hostCheckResult \in CheckResults
    /\ warningDismissed \in BOOLEAN

Init ==
    /\ keyConfig \in {
         [k \in Keys |-> IF k = "k1" THEN "modCmd" ELSE "modCmd"],
         [k \in Keys |-> IF k = "k1" THEN "modCmd" ELSE "action"],
         [k \in Keys |-> IF k = "k1" THEN "action" ELSE "none"]
       }
    /\ sessionConnected = FALSE
    /\ viewOnly = FALSE
    /\ focused = TRUE
    /\ privacyLocked = FALSE
    /\ surfaceReady = FALSE
    /\ touchPhase = [k \in Keys |-> "idle"]
    /\ actionFireCount = [k \in Keys |-> 0]
    /\ hostHeldCmd = FALSE
    /\ emittedWhileBlocked = FALSE
    /\ guideDismissed = FALSE
    /\ guideSheet = "closed"
    /\ macShortcutState \in MacShortcutStates
    /\ lastCheckedMacState = macShortcutState
    /\ hostCheckResult = "unchecked"
    /\ warningDismissed = FALSE

ConnectSession ==
    /\ ~sessionConnected
    /\ sessionConnected' = TRUE
    /\ surfaceReady' = TRUE
    /\ guideSheet' =
         IF ~guideDismissed /\ ~privacyLocked /\ guideSheet = "closed"
         THEN "firstRun"
         ELSE guideSheet
    /\ PerformHostShortcutCheck
    /\ UNCHANGED <<
         keyConfig, viewOnly, focused, privacyLocked,
         touchPhase, actionFireCount, hostHeldCmd, emittedWhileBlocked,
         guideDismissed, macShortcutState
       >>

DisconnectSession ==
    /\ sessionConnected
    /\ sessionConnected' = FALSE
    /\ surfaceReady' = FALSE
    /\ ClearAllHolds
    /\ UNCHANGED <<
         keyConfig, viewOnly, focused, privacyLocked,
         emittedWhileBlocked, guideDismissed, guideSheet,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

SetViewOnly(flag) ==
    /\ viewOnly # flag
    /\ viewOnly' = flag
    /\ IF flag
       THEN ClearAllHolds
       ELSE UNCHANGED <<touchPhase, actionFireCount, hostHeldCmd>>
    /\ UNCHANGED <<
         keyConfig, sessionConnected, focused, privacyLocked, surfaceReady,
         emittedWhileBlocked, guideDismissed, guideSheet,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

SetFocused(flag) ==
    /\ focused # flag
    /\ focused' = flag
    /\ IF ~flag
       THEN ClearAllHolds
       ELSE UNCHANGED <<touchPhase, actionFireCount, hostHeldCmd>>
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, privacyLocked, surfaceReady,
         emittedWhileBlocked, guideDismissed, guideSheet,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

EnterPrivacyLock ==
    /\ ~privacyLocked
    /\ privacyLocked' = TRUE
    /\ guideSheet' = "closed"
    /\ ClearAllHolds
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, surfaceReady,
         emittedWhileBlocked, guideDismissed,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

ExitPrivacyLock ==
    /\ privacyLocked
    /\ privacyLocked' = FALSE
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, surfaceReady,
         touchPhase, actionFireCount, hostHeldCmd, emittedWhileBlocked,
         guideDismissed, guideSheet,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

DropSurfaceReady ==
    /\ surfaceReady
    /\ surfaceReady' = FALSE
    /\ ClearAllHolds
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked,
         emittedWhileBlocked, guideDismissed, guideSheet,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

RestoreSurfaceReady ==
    /\ sessionConnected
    /\ ~surfaceReady
    /\ surfaceReady' = TRUE
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked,
         touchPhase, actionFireCount, hostHeldCmd, emittedWhileBlocked,
         guideDismissed, guideSheet,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

TouchDown(k) ==
    /\ touchPhase[k] = "idle"
    /\ touchPhase' = [touchPhase EXCEPT ![k] = "down"]
    /\ actionFireCount' = [actionFireCount EXCEPT ![k] = 0]
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         hostHeldCmd, emittedWhileBlocked, guideDismissed, guideSheet,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

EvaluateHold(k) ==
    /\ touchPhase[k] = "down"
    /\ keyConfig[k] # "none"
    /\ IF InputAllowed
       THEN /\ touchPhase' = [touchPhase EXCEPT ![k] = "triggered"]
            /\ IF keyConfig[k] = "modCmd"
               THEN /\ hostHeldCmd' = TRUE
                    /\ actionFireCount' = actionFireCount
               ELSE /\ hostHeldCmd' = hostHeldCmd
                    /\ actionFireCount' = [actionFireCount EXCEPT ![k] = @ + 1]
            /\ emittedWhileBlocked' = emittedWhileBlocked
       ELSE UNCHANGED <<touchPhase, actionFireCount, hostHeldCmd, emittedWhileBlocked>>
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         guideDismissed, guideSheet,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

TouchUp(k) ==
    /\ touchPhase[k] # "idle"
    /\ LET nextPhases == [touchPhase EXCEPT ![k] = "idle"]
       IN /\ touchPhase' = nextPhases
          /\ actionFireCount' = [actionFireCount EXCEPT ![k] = 0]
          /\ IF touchPhase[k] = "triggered" /\ keyConfig[k] = "modCmd"
             THEN hostHeldCmd' = AnyKeyHoldingCmd(nextPhases, keyConfig)
             ELSE UNCHANGED hostHeldCmd
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         emittedWhileBlocked, guideDismissed, guideSheet,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

EditToolbarConfig ==
    /\ \E nextCfg \in {
         [k \in Keys |-> IF k = "k1" THEN "modCmd" ELSE "modCmd"],
         [k \in Keys |-> IF k = "k1" THEN "modCmd" ELSE "action"],
         [k \in Keys |-> IF k = "k1" THEN "action" ELSE "none"]
       } :
         /\ nextCfg # keyConfig
         /\ keyConfig' = nextCfg
    /\ ClearAllHolds
    /\ UNCHANGED <<
         sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         emittedWhileBlocked, guideDismissed, guideSheet,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

DismissFirstRunGuide ==
    /\ guideSheet = "firstRun"
    /\ guideSheet' = "closed"
    /\ guideDismissed' = TRUE
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         touchPhase, actionFireCount, hostHeldCmd, emittedWhileBlocked,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

OpenManualGestureList ==
    /\ guideSheet = "closed"
    /\ ~privacyLocked
    /\ guideSheet' = "manualList"
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         touchPhase, actionFireCount, hostHeldCmd, emittedWhileBlocked,
         guideDismissed,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

CloseManualGestureList ==
    /\ guideSheet = "manualList"
    /\ guideSheet' = "closed"
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         touchPhase, actionFireCount, hostHeldCmd, emittedWhileBlocked,
         guideDismissed,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

ChangeMacShortcutState(nextState) ==
    /\ macShortcutState # nextState
    /\ macShortcutState' = nextState
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         touchPhase, actionFireCount, hostHeldCmd, emittedWhileBlocked,
         guideDismissed, guideSheet,
         lastCheckedMacState, hostCheckResult, warningDismissed
       >>

HostRecheckShortcuts ==
    /\ PerformHostShortcutCheck
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         touchPhase, actionFireCount, hostHeldCmd, emittedWhileBlocked,
         guideDismissed, guideSheet, macShortcutState
       >>

HostDismissShortcutWarning ==
    /\ HasAlert(hostCheckResult)
    /\ ~warningDismissed
    /\ warningDismissed' = TRUE
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         touchPhase, actionFireCount, hostHeldCmd, emittedWhileBlocked,
         guideDismissed, guideSheet,
         macShortcutState, lastCheckedMacState, hostCheckResult
       >>

HostReopenShortcutWarning ==
    /\ HasAlert(hostCheckResult)
    /\ warningDismissed
    /\ warningDismissed' = FALSE
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         touchPhase, actionFireCount, hostHeldCmd, emittedWhileBlocked,
         guideDismissed, guideSheet,
         macShortcutState, lastCheckedMacState, hostCheckResult
       >>

Next ==
    \/ ConnectSession
    \/ DisconnectSession
    \/ \E flag \in BOOLEAN : SetViewOnly(flag)
    \/ \E flag \in BOOLEAN : SetFocused(flag)
    \/ EnterPrivacyLock
    \/ ExitPrivacyLock
    \/ DropSurfaceReady
    \/ RestoreSurfaceReady
    \/ \E k \in Keys : TouchDown(k)
    \/ \E k \in Keys : EvaluateHold(k)
    \/ \E k \in Keys : TouchUp(k)
    \/ EditToolbarConfig
    \/ DismissFirstRunGuide
    \/ OpenManualGestureList
    \/ CloseManualGestureList
    \/ \E s \in MacShortcutStates : ChangeMacShortcutState(s)
    \/ HostRecheckShortcuts
    \/ HostDismissShortcutWarning
    \/ HostReopenShortcutWarning

Spec == Init /\ [][Next]_vars

NoHoldEventWhenBlocked ==
    /\ ~emittedWhileBlocked
    /\ (~InputAllowed => ~hostHeldCmd)

NoStuckHeldModifier ==
    hostHeldCmd <=> AnyKeyHoldingCmd(touchPhase, keyConfig)

HeldActionFiresAtMostOnce ==
    \A k \in Keys :
        /\ actionFireCount[k] <= 1
        /\ (touchPhase[k] # "triggered" => actionFireCount[k] = 0)

DismissedGuideStaysHidden ==
    guideDismissed => (guideSheet # "firstRun")

ShortcutWarningMatchesState ==
    /\ (warningDismissed => HasAlert(hostCheckResult))
    /\ (hostCheckResult # "unchecked" =>
          hostCheckResult = ExpectedCheckResult(lastCheckedMacState))

=============================================================================
