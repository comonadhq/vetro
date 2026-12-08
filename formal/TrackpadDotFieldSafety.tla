---- MODULE TrackpadDotFieldSafety ----
EXTENDS Naturals, FiniteSets

Touches == {"f1", "f2"}

VARIABLES
    attached,
    activeTouches,
    energy,
    displaced,
    reducedMotion,
    previewSet,
    displayLinkRunning

vars == <<
    attached,
    activeTouches,
    energy,
    displaced,
    reducedMotion,
    previewSet,
    displayLinkRunning
>>

HasAnimation ==
    activeTouches # {} \/ energy > 0 \/ displaced

Init ==
    /\ attached = FALSE
    /\ activeTouches = {}
    /\ energy = 0
    /\ displaced = FALSE
    /\ reducedMotion = FALSE
    /\ previewSet = FALSE
    /\ displayLinkRunning = FALSE

AttachWindow ==
    /\ ~attached
    /\ attached' = TRUE
    /\ displayLinkRunning' = HasAnimation
    /\ UNCHANGED <<activeTouches, energy, displaced, reducedMotion, previewSet>>

DetachWindow ==
    /\ attached
    /\ attached' = FALSE
    /\ displayLinkRunning' = FALSE
    /\ UNCHANGED <<activeTouches, energy, displaced, reducedMotion, previewSet>>

TouchBegan(t) ==
    /\ t \in Touches
    /\ t \notin activeTouches
    /\ activeTouches' = activeTouches \cup {t}
    /\ energy' = 2
    /\ displayLinkRunning' = attached
    /\ UNCHANGED <<attached, displaced, reducedMotion, previewSet>>

TouchMoved(t) ==
    /\ t \in activeTouches
    /\ energy' = 2
    /\ displaced' = ~reducedMotion
    /\ displayLinkRunning' = attached
    /\ UNCHANGED <<attached, activeTouches, reducedMotion, previewSet>>

TouchEnded(t) ==
    /\ t \in activeTouches
    /\ activeTouches' = activeTouches \ {t}
    /\ displayLinkRunning' = (attached /\ (activeTouches' # {} \/ energy > 0 \/ displaced))
    /\ UNCHANGED <<attached, energy, displaced, reducedMotion, previewSet>>

EndAllTouches ==
    /\ activeTouches # {}
    /\ activeTouches' = {}
    /\ displayLinkRunning' = (attached /\ (energy > 0 \/ displaced))
    /\ UNCHANGED <<attached, energy, displaced, reducedMotion, previewSet>>

SetPreview(flag) ==
    /\ flag \in BOOLEAN
    /\ previewSet # flag
    /\ previewSet' = flag
    /\ displayLinkRunning' = (attached /\ HasAnimation)
    /\ UNCHANGED <<attached, activeTouches, energy, displaced, reducedMotion>>

ToggleReducedMotion ==
    /\ reducedMotion' = ~reducedMotion
    /\ displaced' = IF reducedMotion' THEN FALSE ELSE displaced
    /\ displayLinkRunning' = (attached /\ (activeTouches # {} \/ energy > 0 \/ displaced'))
    /\ UNCHANGED <<attached, activeTouches, energy, previewSet>>

StepFrame ==
    /\ attached
    /\ displayLinkRunning
    /\ IF activeTouches # {}
       THEN /\ energy' = 2
            /\ displaced' = displaced
            /\ displayLinkRunning' = TRUE
       ELSE /\ energy' = IF energy > 0 THEN energy - 1 ELSE 0
            /\ displaced' = FALSE
            /\ displayLinkRunning' = (energy' > 0 \/ displaced')
    /\ UNCHANGED <<attached, activeTouches, reducedMotion, previewSet>>

Next ==
    \/ AttachWindow
    \/ DetachWindow
    \/ \E t \in Touches : TouchBegan(t)
    \/ \E t \in Touches : TouchMoved(t)
    \/ \E t \in Touches : TouchEnded(t)
    \/ EndAllTouches
    \/ \E flag \in BOOLEAN : SetPreview(flag)
    \/ ToggleReducedMotion
    \/ StepFrame

Spec == Init /\ [][Next]_vars /\ WF_vars(StepFrame)

TypeOK ==
    /\ attached \in BOOLEAN
    /\ activeTouches \subseteq Touches
    /\ energy \in 0..2
    /\ displaced \in BOOLEAN
    /\ reducedMotion \in BOOLEAN
    /\ previewSet \in BOOLEAN
    /\ displayLinkRunning \in BOOLEAN

DisplayLinkStoppedWhenDetachedOrIdle ==
    (~attached \/ ~HasAnimation) => ~displayLinkRunning

DisplayLinkMatchesActivity ==
    displayLinkRunning <=> (attached /\ HasAnimation)

ReducedMotionNeverDisplaces ==
    reducedMotion => ~displaced

LiveFieldEventuallySettles ==
    []((attached /\ activeTouches = {} /\ (energy > 0 \/ displaced))
        => <>(activeTouches # {} \/ ~attached \/ (energy = 0 /\ ~displaced /\ ~displayLinkRunning)))

====
