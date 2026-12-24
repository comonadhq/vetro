------------------- MODULE ToolbarHoldAndShortcutSafety -------------------
EXTENDS Integers, FiniteSets

(*
 * Finite safety model for Vetro B15/S3:
 * 1) Toolbar hold-key lifecycle (KeyTouchEngine + PhysicalKeyboardForwarder +
 *    WorkspaceStore+Keyboard):
 *    - Blocked sessions (disconnected, View-Only, unfocused, Privacy Locked, or
 *      not ready SurfaceToken) emit zero hold events (neither held modifiers nor
 *      single-fire actions/shortcuts) and leave zero stuck modifiers.
 *    - Held modifiers emit real key-down on threshold and release on last key lift,
 *      blur, View-Only, Privacy Lock, disconnect, surface reset, or config change.
 *    - Held system actions and shortcuts fire at most once per hold.
 * 2) Client Gesture List:
 *    - The list opens and closes, and Privacy Lock closes it.
 *    - formal/FirstPractice.tla has the practice of the first Session.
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
GuideSheets == {"closed", "manualList"}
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
    /\ guideSheet = "closed"
    /\ macShortcutState \in MacShortcutStates
    /\ lastCheckedMacState = macShortcutState
    /\ hostCheckResult = "unchecked"
    /\ warningDismissed = FALSE

ConnectSession ==
    /\ ~sessionConnected
    /\ sessionConnected' = TRUE
    /\ surfaceReady' = TRUE
    /\ PerformHostShortcutCheck
    /\ UNCHANGED <<
         keyConfig, viewOnly, focused, privacyLocked,
         touchPhase, actionFireCount, hostHeldCmd,
         guideSheet, macShortcutState
       >>

DisconnectSession ==
    /\ sessionConnected
    /\ sessionConnected' = FALSE
    /\ surfaceReady' = FALSE
    /\ ClearAllHolds
    /\ UNCHANGED <<
         keyConfig, viewOnly, focused, privacyLocked,
         guideSheet,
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
         guideSheet,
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
         guideSheet,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

EnterPrivacyLock ==
    /\ ~privacyLocked
    /\ privacyLocked' = TRUE
    /\ guideSheet' = "closed"
    /\ ClearAllHolds
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, surfaceReady,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

ExitPrivacyLock ==
    /\ privacyLocked
    /\ privacyLocked' = FALSE
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, surfaceReady,
         touchPhase, actionFireCount, hostHeldCmd,
         guideSheet,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

DropSurfaceReady ==
    /\ surfaceReady
    /\ surfaceReady' = FALSE
    /\ ClearAllHolds
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked,
         guideSheet,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

RestoreSurfaceReady ==
    /\ sessionConnected
    /\ ~surfaceReady
    /\ surfaceReady' = TRUE
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked,
         touchPhase, actionFireCount, hostHeldCmd,
         guideSheet,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

TouchDown(k) ==
    /\ touchPhase[k] = "idle"
    /\ touchPhase' = [touchPhase EXCEPT ![k] = "down"]
    /\ actionFireCount' = [actionFireCount EXCEPT ![k] = 0]
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         hostHeldCmd, guideSheet,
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
       ELSE UNCHANGED <<touchPhase, actionFireCount, hostHeldCmd>>
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         guideSheet,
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
         guideSheet,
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
         guideSheet,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

OpenManualGestureList ==
    /\ guideSheet = "closed"
    /\ ~privacyLocked
    /\ guideSheet' = "manualList"
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         touchPhase, actionFireCount, hostHeldCmd,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

CloseManualGestureList ==
    /\ guideSheet = "manualList"
    /\ guideSheet' = "closed"
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         touchPhase, actionFireCount, hostHeldCmd,
         macShortcutState, lastCheckedMacState, hostCheckResult, warningDismissed
       >>

ChangeMacShortcutState(nextState) ==
    /\ macShortcutState # nextState
    /\ macShortcutState' = nextState
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         touchPhase, actionFireCount, hostHeldCmd,
         guideSheet,
         lastCheckedMacState, hostCheckResult, warningDismissed
       >>

HostRecheckShortcuts ==
    /\ PerformHostShortcutCheck
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         touchPhase, actionFireCount, hostHeldCmd,
         guideSheet, macShortcutState
       >>

HostDismissShortcutWarning ==
    /\ HasAlert(hostCheckResult)
    /\ ~warningDismissed
    /\ warningDismissed' = TRUE
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         touchPhase, actionFireCount, hostHeldCmd,
         guideSheet,
         macShortcutState, lastCheckedMacState, hostCheckResult
       >>

HostReopenShortcutWarning ==
    /\ HasAlert(hostCheckResult)
    /\ warningDismissed
    /\ warningDismissed' = FALSE
    /\ UNCHANGED <<
         keyConfig, sessionConnected, viewOnly, focused, privacyLocked, surfaceReady,
         touchPhase, actionFireCount, hostHeldCmd,
         guideSheet,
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
    \/ OpenManualGestureList
    \/ CloseManualGestureList
    \/ \E s \in MacShortcutStates : ChangeMacShortcutState(s)
    \/ HostRecheckShortcuts
    \/ HostDismissShortcutWarning
    \/ HostReopenShortcutWarning

Spec == Init /\ [][Next]_vars

NoHoldEventWhenBlocked ==
    ~InputAllowed =>
        /\ ~hostHeldCmd
        /\ \A k \in Keys : actionFireCount[k] = 0

NoStuckHeldModifier ==
    hostHeldCmd <=> AnyKeyHoldingCmd(touchPhase, keyConfig)

HeldActionFiresAtMostOnce ==
    \A k \in Keys :
        /\ actionFireCount[k] <= 1
        /\ (touchPhase[k] # "triggered" => actionFireCount[k] = 0)

TheLockClosesTheList ==
    privacyLocked => guideSheet = "closed"

ShortcutWarningMatchesState ==
    /\ (warningDismissed => HasAlert(hostCheckResult))
    /\ (hostCheckResult # "unchecked" =>
          hostCheckResult = ExpectedCheckResult(lastCheckedMacState))

=============================================================================
