------------------------- MODULE MicrophoneConsent -------------------------
EXTENDS Sequences, Integers

CONSTANTS Apps, MaxLists, MaxAnswers

VARIABLES listening, number, toPhone, phoneApps, phoneNumber, phase, allowed, answers, isHidden, toMac, deviceIsOpen

vars == <<listening, number, toPhone, phoneApps, phoneNumber, phase, allowed, answers, isHidden, toMac, deviceIsOpen>>

TypeOK ==
    /\ listening \subseteq Apps
    /\ number \in 0..MaxLists
    /\ toPhone \in Seq([number : 1..MaxLists, apps : SUBSET Apps])
    /\ phoneApps \subseteq Apps
    /\ phoneNumber \in 0..MaxLists
    /\ phase \in {"off", "asks", "on"}
    /\ allowed \subseteq Apps
    /\ answers \in 0..MaxAnswers
    /\ isHidden \in BOOLEAN
    /\ toMac \in Seq([number : 0..MaxLists, isOn : BOOLEAN])
    /\ deviceIsOpen \in BOOLEAN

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

ChangeListeners(apps) ==
    /\ apps # listening
    /\ number < MaxLists
    /\ listening' = apps
    /\ number' = number + 1
    /\ toPhone' = Append(toPhone, [number |-> number + 1, apps |-> apps])
    /\ deviceIsOpen' = FALSE
    /\ UNCHANGED <<phoneApps, phoneNumber, phase, allowed, answers, isHidden, toMac>>

Answer(isOn, forNumber) == Append(toMac, [number |-> forNumber, isOn |-> isOn])

ReadList ==
    /\ toPhone # <<>>
    /\ toPhone' = Tail(toPhone)
    /\ LET list == Head(toPhone)
           isAllowed == list.apps # {} /\ list.apps \subseteq allowed
       IN /\ phoneApps' = list.apps
          /\ phoneNumber' = list.number
          /\ phase' = IF list.apps = {} THEN "off" ELSE IF isAllowed THEN "on" ELSE "asks"
          /\ toMac' = IF isAllowed THEN Answer(TRUE, list.number) ELSE toMac
    /\ UNCHANGED <<listening, number, allowed, answers, isHidden, deviceIsOpen>>

Allow ==
    /\ phase = "asks"
    /\ ~isHidden
    /\ answers < MaxAnswers
    /\ answers' = answers + 1
    /\ allowed' = allowed \cup phoneApps
    /\ phase' = "on"
    /\ toMac' = Answer(TRUE, phoneNumber)
    /\ UNCHANGED <<listening, number, toPhone, phoneApps, phoneNumber, isHidden, deviceIsOpen>>

StopVoice ==
    /\ phase = "on"
    /\ phase' = "off"
    /\ allowed' = {}
    /\ toMac' = Answer(FALSE, phoneNumber)
    /\ UNCHANGED <<listening, number, toPhone, phoneApps, phoneNumber, answers, isHidden, deviceIsOpen>>

HidePhone ==
    /\ ~isHidden
    /\ isHidden' = TRUE
    /\ allowed' = {}
    /\ phase' = IF phase = "on" THEN "asks" ELSE phase
    /\ toMac' = IF phase = "on" THEN Answer(FALSE, phoneNumber) ELSE toMac
    /\ UNCHANGED <<listening, number, toPhone, phoneApps, phoneNumber, answers, deviceIsOpen>>

ShowPhone ==
    /\ isHidden
    /\ isHidden' = FALSE
    /\ UNCHANGED <<listening, number, toPhone, phoneApps, phoneNumber, phase, allowed, answers, toMac, deviceIsOpen>>

ReadAnswer ==
    /\ toMac # <<>>
    /\ toMac' = Tail(toMac)
    /\ LET answer == Head(toMac)
       IN deviceIsOpen' = IF answer.number = number /\ listening # {} THEN answer.isOn ELSE deviceIsOpen
    /\ UNCHANGED <<listening, number, toPhone, phoneApps, phoneNumber, phase, allowed, answers, isHidden>>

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

Next ==
    \/ \E apps \in SUBSET Apps : ChangeListeners(apps)
    \/ ReadList
    \/ Allow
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

EachStopArrives == (phase = "off") ~> (phase # "off" \/ ~deviceIsOpen)

=============================================================================
