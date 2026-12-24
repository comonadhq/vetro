------------------------- MODULE ScreenInputSafety -------------------------
EXTENDS Integers

Models == {"pointer", "touch"}
Views == {"full", "split"}
Fingers == {"none", "resting", "moving"}
SpaceStates == {"up", "typing", "button"}

VARIABLES
    model,
    view,
    keyboardShown,
    inputAllowed,
    pointerFinger,
    typedDuringTouch,
    space,
    buttonStartedByMove,
    hostButton,
    modifierFinger,
    modifierLatched,
    pointerHoldsModifier,
    hostModifier

vars == <<
    model, view, keyboardShown, inputAllowed, pointerFinger, typedDuringTouch, space,
    buttonStartedByMove, hostButton, modifierFinger, modifierLatched, pointerHoldsModifier, hostModifier
>>

screen == <<model, view, keyboardShown, inputAllowed>>
modifiers == <<modifierFinger, modifierLatched, pointerHoldsModifier, hostModifier>>

Init ==
    /\ model \in Models
    /\ view \in Views
    /\ keyboardShown = TRUE
    /\ inputAllowed = TRUE
    /\ pointerFinger = "none"
    /\ typedDuringTouch = FALSE
    /\ space = "up"
    /\ buttonStartedByMove = TRUE
    /\ hostButton = FALSE
    /\ modifierFinger = FALSE
    /\ modifierLatched = FALSE
    /\ pointerHoldsModifier = FALSE
    /\ hostModifier = FALSE

LandFinger ==
    /\ inputAllowed
    /\ pointerFinger = "none"
    /\ pointerFinger' = "resting"
    /\ typedDuringTouch' = FALSE
    /\ UNCHANGED <<screen, space, buttonStartedByMove, hostButton, modifiers>>

MoveFinger ==
    /\ pointerFinger = "resting"
    /\ pointerFinger' = "moving"
    /\ UNCHANGED <<screen, typedDuringTouch, space, buttonStartedByMove, hostButton, modifiers>>

LiftFinger ==
    /\ pointerFinger # "none"
    /\ pointerFinger' = "none"
    /\ UNCHANGED <<screen, typedDuringTouch, space, buttonStartedByMove, hostButton, modifiers>>

TypeKey ==
    /\ keyboardShown
    /\ inputAllowed
    /\ typedDuringTouch' = (pointerFinger # "none")
    /\ modifierLatched' = FALSE
    /\ UNCHANGED <<screen, pointerFinger, space, buttonStartedByMove, hostButton,
                   modifierFinger, pointerHoldsModifier, hostModifier>>

PressSpace ==
    /\ keyboardShown
    /\ inputAllowed
    /\ space = "up"
    /\ IF pointerFinger = "moving" /\ ~typedDuringTouch
       THEN /\ space' = "button"
            /\ buttonStartedByMove' = (pointerFinger = "moving" /\ ~typedDuringTouch)
            /\ hostButton' = TRUE
            /\ pointerHoldsModifier' = modifierLatched
            /\ hostModifier' = (hostModifier \/ modifierLatched)
            /\ modifierLatched' = FALSE
       ELSE /\ space' = "typing"
            /\ UNCHANGED <<buttonStartedByMove, hostButton, pointerHoldsModifier, hostModifier, modifierLatched>>
    /\ UNCHANGED <<screen, pointerFinger, typedDuringTouch, modifierFinger>>

LiftSpace ==
    /\ space # "up"
    /\ space' = "up"
    /\ hostButton' = FALSE
    /\ pointerHoldsModifier' = FALSE
    /\ hostModifier' = modifierFinger
    /\ typedDuringTouch' = (typedDuringTouch \/ (space = "typing" /\ pointerFinger # "none"))
    /\ modifierLatched' = (modifierLatched /\ space # "typing")
    /\ UNCHANGED <<screen, pointerFinger, buttonStartedByMove, modifierFinger>>

PressModifier ==
    /\ keyboardShown
    /\ inputAllowed
    /\ ~modifierFinger
    /\ modifierFinger' = TRUE
    /\ modifierLatched' = FALSE
    /\ hostModifier' = TRUE
    /\ UNCHANGED <<screen, pointerFinger, typedDuringTouch, space, buttonStartedByMove, hostButton,
                   pointerHoldsModifier>>

LiftModifier ==
    /\ modifierFinger
    /\ modifierFinger' = FALSE
    /\ modifierLatched' \in BOOLEAN
    /\ hostModifier' = pointerHoldsModifier
    /\ UNCHANGED <<screen, pointerFinger, typedDuringTouch, space, buttonStartedByMove, hostButton,
                   pointerHoldsModifier>>

ChangeModelOrView ==
    /\ \/ /\ model' \in Models \ {model}
          /\ view' = view
       \/ /\ view' \in Views \ {view}
          /\ model' = model
    /\ pointerFinger' = "none"
    /\ hostButton' = FALSE
    /\ pointerHoldsModifier' = FALSE
    /\ hostModifier' = modifierFinger
    /\ space' = "up"
    /\ UNCHANGED <<keyboardShown, inputAllowed, typedDuringTouch, buttonStartedByMove, modifierFinger,
                   modifierLatched>>

ToggleKeyboard ==
    /\ keyboardShown' = ~keyboardShown
    /\ space' = "up"
    /\ hostButton' = FALSE
    /\ modifierFinger' = FALSE
    /\ pointerHoldsModifier' = FALSE
    /\ hostModifier' = FALSE
    /\ UNCHANGED <<model, view, inputAllowed, pointerFinger, typedDuringTouch, buttonStartedByMove, modifierLatched>>

BlockInput ==
    /\ inputAllowed
    /\ inputAllowed' = FALSE
    /\ pointerFinger' = "none"
    /\ space' = "up"
    /\ hostButton' = FALSE
    /\ modifierFinger' = FALSE
    /\ modifierLatched' = FALSE
    /\ pointerHoldsModifier' = FALSE
    /\ hostModifier' = FALSE
    /\ UNCHANGED <<model, view, keyboardShown, typedDuringTouch, buttonStartedByMove>>

AllowInput ==
    /\ ~inputAllowed
    /\ inputAllowed' = TRUE
    /\ UNCHANGED <<model, view, keyboardShown, pointerFinger, typedDuringTouch, space, buttonStartedByMove,
                   hostButton, modifiers>>

Next ==
    \/ LandFinger
    \/ MoveFinger
    \/ LiftFinger
    \/ TypeKey
    \/ PressSpace
    \/ LiftSpace
    \/ PressModifier
    \/ LiftModifier
    \/ ChangeModelOrView
    \/ ToggleKeyboard
    \/ BlockInput
    \/ AllowInput

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ model \in Models
    /\ view \in Views
    /\ keyboardShown \in BOOLEAN
    /\ inputAllowed \in BOOLEAN
    /\ pointerFinger \in Fingers
    /\ typedDuringTouch \in BOOLEAN
    /\ space \in SpaceStates
    /\ buttonStartedByMove \in BOOLEAN
    /\ hostButton \in BOOLEAN
    /\ modifierFinger \in BOOLEAN
    /\ modifierLatched \in BOOLEAN
    /\ pointerHoldsModifier \in BOOLEAN
    /\ hostModifier \in BOOLEAN

ButtonNeedsHeldSpace == hostButton <=> space = "button"

SpaceClicksOnlyWhileAFingerMoves == buttonStartedByMove

ModifierHasAHolder == hostModifier <=> (modifierFinger \/ pointerHoldsModifier)

PointerHoldEndsWithTheButton == pointerHoldsModifier => hostButton

BlockedInputHoldsNothing == ~inputAllowed => (~hostButton /\ ~hostModifier)

HiddenKeyboardHoldsNothing == ~keyboardShown => (~hostButton /\ ~hostModifier)

=============================================================================
