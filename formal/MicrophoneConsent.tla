------------------------- MODULE MicrophoneConsent -------------------------
EXTENDS Sequences, Integers

CONSTANTS Apps, MaxLists, MaxAnswers

VARIABLES listening, number, toPhone, phoneApps, phoneNumber, phase, allowed, answers, isHidden, toMac, deviceIsOpen,
          seen, hasBadge, capture, tapped

mac == <<listening, number, deviceIsOpen>>
list == <<phoneApps, phoneNumber>>
voice == <<hasBadge, capture>>
vars == <<mac, list, voice, toPhone, phase, allowed, answers, isHidden, toMac, seen, tapped>>

TypeOK ==
    /\ listening \subseteq Apps
    /\ number \in 0..MaxLists
    /\ toPhone \in Seq([number : 1..MaxLists, apps : SUBSET Apps])
    /\ phoneApps \subseteq Apps
    /\ phoneNumber \in 0..MaxLists
    /\ phase \in {"off", "asks", "starts", "on"}
    /\ allowed \subseteq Apps
    /\ answers \in 0..MaxAnswers
    /\ isHidden \in BOOLEAN
    /\ toMac \in Seq([number : 0..MaxLists, isOn : BOOLEAN])
    /\ deviceIsOpen \in BOOLEAN
    /\ seen \in 0..MaxLists
    /\ hasBadge \in BOOLEAN
    /\ capture \in {"off", "waits", "runs"}
    /\ tapped \subseteq Apps

Init ==
    /\ listening = {}
    /\ number = 0
    /\ toPhone = <<>>
    /\ phoneApps = {}
    /\ phoneNumber = 0
    /\ phase = "off"
    /\ allowed = {}
    /\ answers = 0
    /\ isHidden = FALSE
    /\ toMac = <<>>
    /\ deviceIsOpen = FALSE
    /\ seen = 0
    /\ hasBadge = FALSE
    /\ capture = "off"
    /\ tapped = {}

Answer(isOn, forNumber) == Append(toMac, [number |-> forNumber, isOn |-> isOn])

StopCapture ==
    /\ capture' = IF capture = "runs" THEN "off" ELSE capture
    /\ hasBadge' = FALSE

ChangeListeners(apps) ==
    /\ apps # listening
    /\ number < MaxLists
    /\ listening' = apps
    /\ number' = number + 1
    /\ toPhone' = Append(toPhone, [number |-> number + 1, apps |-> apps])
    /\ deviceIsOpen' = FALSE
    /\ UNCHANGED <<list, voice, phase, allowed, answers, isHidden, toMac, seen, tapped>>

ReadList ==
    /\ toPhone # <<>>
    /\ capture # "waits"
    /\ toPhone' = Tail(toPhone)
    /\ LET next == Head(toPhone)
           isAllowed == next.apps # {} /\ next.apps \subseteq allowed
       IN /\ phoneApps' = next.apps
          /\ phoneNumber' = next.number
          /\ IF isAllowed /\ phase = "on"
             THEN /\ toMac' = Answer(TRUE, next.number)
                  /\ UNCHANGED <<voice, phase>>
             ELSE IF isAllowed
             THEN /\ phase' = "starts"
                  /\ hasBadge' = TRUE
                  /\ capture' = "waits"
                  /\ UNCHANGED toMac
             ELSE /\ phase' = IF next.apps = {} THEN "off" ELSE "asks"
                  /\ StopCapture
                  /\ UNCHANGED toMac
    /\ UNCHANGED <<mac, allowed, answers, isHidden, seen, tapped>>

SeeTheQuestion ==
    /\ phase = "asks"
    /\ ~isHidden
    /\ seen # phoneNumber
    /\ seen' = phoneNumber
    /\ UNCHANGED <<mac, list, voice, toPhone, phase, allowed, answers, isHidden, toMac, tapped>>

Allow ==
    /\ phase = "asks"
    /\ ~isHidden
    /\ seen = phoneNumber
    /\ capture = "off"
    /\ answers < MaxAnswers
    /\ answers' = answers + 1
    /\ allowed' = allowed \cup phoneApps
    /\ tapped' = IF seen = phoneNumber THEN tapped \cup phoneApps ELSE tapped
    /\ phase' = "starts"
    /\ hasBadge' = TRUE
    /\ capture' = "waits"
    /\ UNCHANGED <<mac, list, toPhone, isHidden, toMac, seen>>

FinishTheStart ==
    /\ capture = "waits"
    /\ IF phase = "starts"
       THEN /\ capture' = "runs"
            /\ phase' = "on"
            /\ toMac' = Answer(TRUE, phoneNumber)
       ELSE /\ capture' = "off"
            /\ UNCHANGED <<phase, toMac>>
    /\ UNCHANGED <<mac, list, toPhone, allowed, answers, isHidden, seen, hasBadge, tapped>>

StopVoice ==
    /\ phase \in {"starts", "on"}
    /\ phase' = "off"
    /\ allowed' = {}
    /\ tapped' = {}
    /\ toMac' = Answer(FALSE, phoneNumber)
    /\ StopCapture
    /\ UNCHANGED <<mac, list, toPhone, answers, isHidden, seen>>

HidePhone ==
    /\ ~isHidden
    /\ isHidden' = TRUE
    /\ allowed' = {}
    /\ tapped' = {}
    /\ seen' = 0
    /\ IF phase \in {"starts", "on"}
       THEN /\ phase' = "asks"
            /\ toMac' = Answer(FALSE, phoneNumber)
            /\ StopCapture
       ELSE UNCHANGED <<voice, phase, toMac>>
    /\ UNCHANGED <<mac, list, toPhone, answers>>

ShowPhone ==
    /\ isHidden
    /\ isHidden' = FALSE
    /\ UNCHANGED <<mac, list, voice, toPhone, phase, allowed, answers, toMac, seen, tapped>>

ReadAnswer ==
    /\ toMac # <<>>
    /\ toMac' = Tail(toMac)
    /\ LET answer == Head(toMac)
       IN deviceIsOpen' = IF answer.number = number /\ listening # {} THEN answer.isOn ELSE deviceIsOpen
    /\ UNCHANGED <<listening, number, list, voice, toPhone, phase, allowed, answers, isHidden, seen, tapped>>

EndSession ==
    /\ listening' = {}
    /\ number' = 0
    /\ toPhone' = <<>>
    /\ phoneApps' = {}
    /\ phoneNumber' = 0
    /\ phase' = "off"
    /\ allowed' = {}
    /\ answers' = 0
    /\ isHidden' = FALSE
    /\ toMac' = <<>>
    /\ deviceIsOpen' = FALSE
    /\ seen' = 0
    /\ tapped' = {}
    /\ StopCapture

Next ==
    \/ \E apps \in SUBSET Apps : ChangeListeners(apps)
    \/ ReadList
    \/ SeeTheQuestion
    \/ Allow
    \/ FinishTheStart
    \/ StopVoice
    \/ HidePhone
    \/ ShowPhone
    \/ ReadAnswer
    \/ EndSession

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(ReadAnswer)

NoAppHearsWithoutConsent == deviceIsOpen => listening # {} /\ (toMac = <<>> => listening \subseteq allowed)

AStoppedPhoneIsSilent == phase # "on" /\ toPhone = <<>> /\ toMac = <<>> => ~deviceIsOpen

AHiddenPhoneIsSilent == isHidden => phase # "on"

ARunningCaptureHasItsBadge == capture = "runs" => hasBadge /\ phase = "on"

TheVoiceNeedsATapForEachApp == phase \in {"starts", "on"} => phoneApps \subseteq tapped

EachStopArrives == (phase = "off") ~> (phase # "off" \/ ~deviceIsOpen)

=============================================================================
