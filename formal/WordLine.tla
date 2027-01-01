------------------------------ MODULE WordLine ------------------------------
EXTENDS Integers, Sequences

CONSTANTS MaxSentences, MaxLines

VARIABLES page, phone, mic, phoneSentence, toMac, toPhone, mac, macSentence, bar, isBlocked, hasSession, lines,
          openedByTap, ear, card, locked, approved, actedInABlock, ranAlone

phoneSide == <<page, phone, mic, phoneSentence, openedByTap>>
request == <<card, locked, approved>>
faults == <<actedInABlock, ranAlone>>
ask == <<ear, request, faults>>
macSide == <<mac, macSentence, bar, ask>>
wire == <<toMac, toPhone>>
world == <<isBlocked, hasSession, lines>>
vars == <<phoneSide, macSide, wire, world>>

Numbers == 1..MaxSentences

TypeOK ==
    /\ page \in BOOLEAN
    /\ phone \in {"off", "waits", "open"}
    /\ mic \in BOOLEAN
    /\ phoneSentence \in Numbers
    /\ toMac \in Seq([kind : {"hears", "closed"}, sentence : Numbers])
    /\ toPhone \in Seq([kind : {"state", "ended"}, sentence : Numbers])
    /\ mac \in {"off", "open"}
    /\ macSentence \in Numbers
    /\ bar \in BOOLEAN
    /\ isBlocked \in BOOLEAN
    /\ hasSession \in BOOLEAN
    /\ lines \in 0..MaxLines
    /\ openedByTap \in BOOLEAN
    /\ ear \in {"empty", "phone"}
    /\ card \in {"none", "phone", "hand"}
    /\ locked \in BOOLEAN
    /\ approved \in {"no", "hand", "voice"}
    /\ actedInABlock \in BOOLEAN
    /\ ranAlone \in BOOLEAN

Init ==
    /\ page = FALSE
    /\ phone = "off"
    /\ mic = FALSE
    /\ phoneSentence = 1
    /\ toMac = <<>>
    /\ toPhone = <<>>
    /\ mac = "off"
    /\ macSentence = 1
    /\ bar = FALSE
    /\ isBlocked = FALSE
    /\ hasSession = FALSE
    /\ lines = 0
    /\ openedByTap = FALSE
    /\ ear = "empty"
    /\ card = "none"
    /\ locked = FALSE
    /\ approved = "no"
    /\ actedInABlock = FALSE
    /\ ranAlone = FALSE

MayListen == ~isBlocked /\ ~hasSession
MayTalk == MayListen /\ card # "hand"

Tap ==
    /\ phone = "off"
    /\ mac = "off"
    /\ lines < MaxLines
    /\ lines' = lines + 1
    /\ page' = TRUE
    /\ phone' = "waits"
    /\ openedByTap' = TRUE
    /\ phoneSentence' = 1
    /\ macSentence' = 1
    /\ toMac' = <<>>
    /\ mac' = IF MayTalk THEN "open" ELSE "off"
    /\ toPhone' = <<[kind |-> IF MayTalk THEN "state" ELSE "ended", sentence |-> 1]>>
    /\ UNCHANGED <<mic, bar, isBlocked, hasSession, ask>>

EndPhone ==
    /\ phone' = "off"
    /\ mic' = FALSE
    /\ openedByTap' = FALSE

PhoneReads ==
    /\ toPhone # <<>>
    /\ toPhone' = Tail(toPhone)
    /\ LET message == Head(toPhone)
       IN IF phone = "off" THEN UNCHANGED <<phone, mic, phoneSentence, openedByTap>>
          ELSE IF message.kind = "ended" THEN EndPhone /\ UNCHANGED phoneSentence
          ELSE /\ phone' = "open"
               /\ mic' = page
               /\ phoneSentence' = IF message.sentence > phoneSentence THEN message.sentence ELSE phoneSentence
               /\ UNCHANGED openedByTap
    /\ UNCHANGED <<page, macSide, toMac, world>>

Speak ==
    /\ mic
    /\ Len(toMac) < 2
    /\ toMac' = Append(toMac, [kind |-> "hears", sentence |-> phoneSentence])
    /\ UNCHANGED <<phoneSide, macSide, toPhone, world>>

LeavePage ==
    /\ page
    /\ page' = FALSE
    /\ EndPhone
    /\ toMac' = IF phone = "off" THEN toMac ELSE Append(toMac, [kind |-> "closed", sentence |-> phoneSentence])
    /\ UNCHANGED <<phoneSentence, macSide, toPhone, world>>

EndMac(tells) ==
    /\ mac' = "off"
    /\ toPhone' = IF mac = "open" /\ tells THEN Append(toPhone, [kind |-> "ended", sentence |-> macSentence]) ELSE toPhone

MacReads ==
    /\ toMac # <<>>
    /\ toMac' = Tail(toMac)
    /\ LET message == Head(toMac)
       IN IF mac = "off" THEN UNCHANGED <<mac, bar, ear, toPhone>>
          ELSE IF message.kind = "closed"
          THEN EndMac(FALSE) /\ UNCHANGED <<bar, ear>>
          ELSE IF ~MayListen
          THEN EndMac(TRUE) /\ ear' = "empty" /\ UNCHANGED bar
          ELSE /\ bar' = TRUE
               /\ ear' = IF message.sentence < macSentence THEN ear ELSE "phone"
               /\ UNCHANGED <<mac, toPhone>>
    /\ UNCHANGED <<phoneSide, macSentence, request, faults, world>>

UseWord ==
    /\ ear = "phone"
    /\ MayListen
    /\ ear' = "empty"
    /\ actedInABlock' = (actedInABlock \/ ~MayListen)
    /\ locked' = TRUE
    /\ UNCHANGED <<phoneSide, mac, macSentence, bar, ranAlone, wire, world>>

SayRequest ==
    /\ UseWord
    /\ card' = "phone"
    /\ approved' = "no"

SayYes ==
    /\ UseWord
    /\ card # "none"
    /\ UNCHANGED <<card, approved>>

TypeRequest ==
    /\ card = "none"
    /\ MayListen
    /\ card' = "hand"
    /\ locked' = FALSE
    /\ approved' = "no"
    /\ UNCHANGED <<phoneSide, mac, macSentence, bar, ear, faults, wire, world>>

ChangeRequest ==
    /\ card # "none"
    /\ approved' = "no"
    /\ UNCHANGED <<phoneSide, mac, macSentence, bar, ear, card, locked, faults, wire, world>>

ClickDoIt ==
    /\ card # "none"
    /\ approved' = "hand"
    /\ UNCHANGED <<phoneSide, mac, macSentence, bar, ear, card, locked, faults, wire, world>>

RunStep(next) ==
    /\ card # "none"
    /\ approved # "no" \/ ~locked
    /\ MayListen
    /\ actedInABlock' = (actedInABlock \/ ~MayListen)
    /\ ranAlone' = (ranAlone \/ approved = "voice" \/ (card = "phone" /\ approved # "hand"))
    /\ card' = next
    /\ approved' = "no"
    /\ UNCHANGED <<phoneSide, mac, macSentence, bar, ear, locked, wire, world>>

Cut ==
    /\ mac = "open"
    /\ bar
    /\ macSentence < MaxSentences
    /\ Len(toPhone) < 2
    /\ macSentence' = macSentence + 1
    /\ toPhone' = Append(toPhone, [kind |-> "state", sentence |-> macSentence + 1])
    /\ UNCHANGED <<phoneSide, mac, bar, ask, toMac, world>>

StopOnTheMac ==
    /\ mac = "open"
    /\ EndMac(TRUE)
    /\ ear' = "empty"
    /\ UNCHANGED <<phoneSide, macSentence, bar, request, faults, toMac, world>>

Block ==
    /\ ~isBlocked
    /\ isBlocked' = TRUE
    /\ UNCHANGED <<phoneSide, macSide, wire, hasSession, lines>>

Unblock ==
    /\ isBlocked
    /\ isBlocked' = FALSE
    /\ UNCHANGED <<phoneSide, macSide, wire, hasSession, lines>>

StartSession ==
    /\ ~hasSession
    /\ hasSession' = TRUE
    /\ UNCHANGED <<phoneSide, macSide, wire, isBlocked, lines>>

EndSession ==
    /\ hasSession
    /\ hasSession' = FALSE
    /\ UNCHANGED <<phoneSide, macSide, wire, isBlocked, lines>>

MacNoticesTheBlock ==
    /\ mac = "open"
    /\ ~MayListen
    /\ EndMac(TRUE)
    /\ ear' = "empty"
    /\ UNCHANGED <<phoneSide, macSentence, bar, request, faults, toMac, world>>

LoseTheNetwork ==
    /\ phone # "off" \/ mac # "off"
    /\ EndPhone
    /\ mac' = "off"
    /\ toMac' = <<>>
    /\ toPhone' = <<>>
    /\ UNCHANGED <<page, phoneSentence, macSentence, bar, ask, world>>

Next ==
    \/ Tap
    \/ PhoneReads
    \/ Speak
    \/ LeavePage
    \/ MacReads
    \/ SayRequest
    \/ SayYes
    \/ TypeRequest
    \/ ChangeRequest
    \/ ClickDoIt
    \/ RunStep("none")
    \/ RunStep(card)
    \/ Cut
    \/ StopOnTheMac
    \/ Block
    \/ Unblock
    \/ StartSession
    \/ EndSession
    \/ MacNoticesTheBlock
    \/ LoseTheNetwork

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(PhoneReads)
    /\ WF_vars(MacReads)
    /\ WF_vars(MacNoticesTheBlock)
    /\ WF_vars(LoseTheNetwork /\ (mac = "off" \/ phone = "off"))

NoMicrophoneWithNoPage == mic => page /\ phone = "open"

OnlyATapOpensTheMicrophone == mic => openedByTap

NoWordActsInABlockOrASession == ~actedInABlock

ABlockEndsTheLine == (mac = "open" /\ ~MayListen) ~> (mac = "off" \/ MayListen)

WordsApproveNothing == ~ranAlone

EachEndClosesTheMicrophone == (mac = "off" /\ mic) ~> ~mic

=============================================================================
