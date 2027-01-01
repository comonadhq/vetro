------------------------------ MODULE WordLine ------------------------------
EXTENDS Integers, Sequences

CONSTANTS MaxSentences, MaxLines

VARIABLES page, phone, mic, phoneSentence, toMac, toPhone, mac, macSentence, bar, isBlocked, hasSession, lines,
          openedByTap, heard, approvals

phoneSide == <<page, phone, mic, phoneSentence, openedByTap>>
macSide == <<mac, macSentence, bar, heard, approvals>>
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
    /\ heard \in {"none", "allowed", "late"}
    /\ approvals = 0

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
    /\ heard = "none"
    /\ approvals = 0

MayListen == ~isBlocked /\ ~hasSession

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
    /\ mac' = IF MayListen THEN "open" ELSE "off"
    /\ toPhone' = <<[kind |-> IF MayListen THEN "state" ELSE "ended", sentence |-> 1]>>
    /\ UNCHANGED <<mic, bar, isBlocked, hasSession, heard, approvals>>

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
       IN IF mac = "off" THEN UNCHANGED <<mac, bar, heard, toPhone>>
          ELSE IF message.kind = "closed"
          THEN EndMac(FALSE) /\ UNCHANGED <<bar, heard>>
          ELSE IF ~MayListen
          THEN EndMac(TRUE) /\ UNCHANGED <<bar, heard>>
          ELSE /\ bar' = TRUE
               /\ heard' = IF message.sentence < macSentence THEN heard
                           ELSE IF MayListen THEN "allowed" ELSE "late"
               /\ UNCHANGED <<mac, toPhone>>
    /\ UNCHANGED <<phoneSide, macSentence, approvals, world>>

Cut ==
    /\ mac = "open"
    /\ bar
    /\ macSentence < MaxSentences
    /\ Len(toPhone) < 2
    /\ macSentence' = macSentence + 1
    /\ toPhone' = Append(toPhone, [kind |-> "state", sentence |-> macSentence + 1])
    /\ UNCHANGED <<phoneSide, mac, bar, heard, approvals, toMac, world>>

StopOnTheMac ==
    /\ mac = "open"
    /\ EndMac(TRUE)
    /\ UNCHANGED <<phoneSide, macSentence, bar, heard, approvals, toMac, world>>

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
    /\ UNCHANGED <<phoneSide, macSentence, bar, heard, approvals, toMac, world>>

LoseTheNetwork ==
    /\ phone # "off" \/ mac # "off"
    /\ EndPhone
    /\ mac' = "off"
    /\ toMac' = <<>>
    /\ toPhone' = <<>>
    /\ UNCHANGED <<page, phoneSentence, macSentence, bar, heard, approvals, world>>

Next ==
    \/ Tap
    \/ PhoneReads
    \/ Speak
    \/ LeavePage
    \/ MacReads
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

NoWordActsInABlockOrASession == heard # "late"

ABlockEndsTheLine == (mac = "open" /\ ~MayListen) ~> (mac = "off" \/ MayListen)

WordsApproveNothing == approvals = 0

EachEndClosesTheMicrophone == (mac = "off" /\ mic) ~> ~mic

=============================================================================
