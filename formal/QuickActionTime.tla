---- MODULE QuickActionTime ----
EXTENDS Integers

VARIABLES ips, answer, replyTime, clock, limit, address, ip, phase, lastStart, requests, isCut, isSkipped

vars == <<ips, answer, replyTime, clock, limit, address, ip, phase, lastStart, requests, isCut, isSkipped>>

place == <<ips, answer, replyTime>>

ForAnAddress == 4
ForAll == 6
ForTheReply == 4
Addresses == 1..3
Answers == {"silent", "refused", "mac"}

Smaller(a, b) == IF a < b THEN a ELSE b

TypeOK ==
    /\ ips \in [Addresses -> 1..2]
    /\ answer \in [Addresses -> [1..2 -> Answers]]
    /\ replyTime \in {0, ForTheReply}
    /\ clock \in 0..40
    /\ limit \in 0..ForAnAddress
    /\ address \in 0..3
    /\ ip \in 1..2
    /\ phase \in {"next", "dial", "sent", "done", "unknown", "failed"}
    /\ lastStart \in 0..40
    /\ requests \in 0..3
    /\ isCut \in BOOLEAN
    /\ isSkipped \in BOOLEAN

Init ==
    /\ ips \in [Addresses -> 1..2]
    /\ answer \in [Addresses -> [1..2 -> Answers]]
    /\ replyTime \in {0, ForTheReply}
    /\ clock = 0
    /\ limit = 0
    /\ address = 0
    /\ ip = 1
    /\ phase = "next"
    /\ lastStart = 0
    /\ requests = 0
    /\ isCut = FALSE
    /\ isSkipped = FALSE

StartAddress ==
    /\ phase = "next"
    /\ address < 3
    /\ clock < ForAll
    /\ address' = address + 1
    /\ ip' = 1
    /\ limit' = Smaller(ForAnAddress, ForAll - clock)
    /\ lastStart' = clock
    /\ phase' = "dial"
    /\ UNCHANGED <<place, clock, requests, isCut, isSkipped>>

Leave(rest) ==
    IF ip < ips[address] /\ rest > 0
    THEN /\ ip' = ip + 1
         /\ UNCHANGED <<phase, isSkipped>>
    ELSE /\ phase' = "next"
         /\ isSkipped' = (isSkipped \/ ip < ips[address])
         /\ UNCHANGED ip

Silence ==
    /\ phase = "dial"
    /\ answer[address][ip] = "silent"
    /\ LET part == limit \div (ips[address] - ip + 1) IN
        /\ clock' = clock + part
        /\ limit' = limit - part
        /\ Leave(limit - part)
    /\ UNCHANGED <<place, address, lastStart, requests, isCut>>

Refusal ==
    /\ phase = "dial"
    /\ answer[address][ip] = "refused"
    /\ Leave(limit)
    /\ UNCHANGED <<place, clock, limit, address, lastStart, requests, isCut>>

SendRequest ==
    /\ phase = "dial"
    /\ answer[address][ip] = "mac"
    /\ requests' = requests + 1
    /\ phase' = "sent"
    /\ UNCHANGED <<place, clock, limit, address, ip, lastStart, isCut, isSkipped>>

GetReply ==
    /\ phase = "sent"
    /\ clock' = clock + replyTime
    /\ isCut' = (replyTime > ForTheReply)
    /\ phase' = "done"
    /\ UNCHANGED <<place, limit, address, ip, lastStart, requests, isSkipped>>

LoseReply ==
    /\ phase = "sent"
    /\ clock' = clock + ForTheReply
    /\ phase' = "unknown"
    /\ UNCHANGED <<place, limit, address, ip, lastStart, requests, isCut, isSkipped>>

GiveUp ==
    /\ phase = "next"
    /\ address = 3 \/ clock >= ForAll
    /\ phase' = "failed"
    /\ UNCHANGED <<place, clock, limit, address, ip, lastStart, requests, isCut, isSkipped>>

Rest ==
    /\ phase \in {"done", "unknown", "failed"}
    /\ UNCHANGED vars

Next == StartAddress \/ Silence \/ Refusal \/ SendRequest \/ GetReply \/ LoseReply \/ GiveUp \/ Rest

Spec == Init /\ [][Next]_vars

NoAddressStartsLate == lastStart < ForAll

ASilentIPHidesNoOther == ~isSkipped

ARequestIsNeverCut == ~isCut

TheMacGetsOneRequest == requests <= 1

TheActionEnds == clock <= ForAll + (IF requests = 0 THEN 0 ELSE ForTheReply)
====
