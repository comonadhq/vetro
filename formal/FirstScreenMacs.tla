-------------------------- MODULE FirstScreenMacs --------------------------
EXTENDS Naturals

OldAge == 2

VARIABLES
    active,
    appLock,
    locked,
    session,
    prompt,
    cover,
    screenOn,
    fact,
    age,
    checking,
    lastWord

vars == <<active, appLock, locked, session, prompt, cover, screenOn, fact, age, checking, lastWord>>

Shown == IF fact # "none" /\ age < OldAge THEN fact ELSE "unknown"

TypeOK ==
    /\ active \in BOOLEAN
    /\ appLock \in BOOLEAN
    /\ locked \in BOOLEAN
    /\ session \in BOOLEAN
    /\ prompt \in BOOLEAN
    /\ cover \in BOOLEAN
    /\ screenOn \in BOOLEAN
    /\ fact \in {"none", "awake", "asleep"}
    /\ age \in 0..OldAge
    /\ checking \in BOOLEAN
    /\ lastWord \in {"none", "answered", "closed", "sleeps", "lost"}

Init ==
    /\ active = TRUE
    /\ appLock \in BOOLEAN
    /\ locked = FALSE
    /\ session = FALSE
    /\ prompt = FALSE
    /\ cover = FALSE
    /\ screenOn = FALSE
    /\ fact = "none"
    /\ age = 0
    /\ checking = FALSE
    /\ lastWord = "none"

Connect ==
    /\ active
    /\ ~locked
    /\ ~session
    /\ session' = TRUE
    /\ screenOn' = TRUE
    /\ fact' = "awake"
    /\ age' = 0
    /\ checking' = FALSE
    /\ lastWord' = "answered"
    /\ UNCHANGED <<active, appLock, locked, cover, prompt>>

EndSession(word) ==
    /\ session
    /\ session' = FALSE
    /\ screenOn' = FALSE
    /\ fact' = CASE word = "closed" -> "awake" [] word = "sleeps" -> "asleep" [] OTHER -> "none"
    /\ age' = 0
    /\ lastWord' = word
    /\ UNCHANGED <<active, appLock, locked, cover, checking, prompt>>

HideTheApp ==
    /\ active
    /\ active' = FALSE
    /\ cover' = TRUE
    /\ checking' = FALSE
    /\ UNCHANGED <<appLock, locked, session, screenOn, fact, age, lastWord, prompt>>

LeaveTheApp ==
    /\ ~prompt
    /\ active' = FALSE
    /\ cover' = TRUE
    /\ locked' = appLock
    /\ screenOn' = (session /\ ~appLock)
    /\ checking' = FALSE
    /\ UNCHANGED <<appLock, session, fact, age, lastWord, prompt>>

ReturnToTheApp ==
    /\ ~active
    /\ ~prompt
    /\ active' = TRUE
    /\ cover' = locked
    /\ UNCHANGED <<appLock, locked, session, screenOn, fact, age, checking, lastWord, prompt>>

ReturnAfterALongInterruption ==
    /\ ~active
    /\ ~prompt
    /\ appLock
    /\ active' = TRUE
    /\ locked' = TRUE
    /\ cover' = TRUE
    /\ screenOn' = FALSE
    /\ UNCHANGED <<appLock, session, fact, age, checking, lastWord, prompt>>

StartPrompt ==
    /\ active
    /\ session
    /\ ~locked
    /\ active' = FALSE
    /\ prompt' = TRUE
    /\ UNCHANGED <<appLock, locked, session, cover, screenOn, fact, age, checking, lastWord>>

ApprovePrompt ==
    /\ prompt
    /\ prompt' = FALSE
    /\ active' = TRUE
    /\ UNCHANGED <<appLock, locked, session, cover, screenOn, fact, age, checking, lastWord>>

LeaveDuringPrompt ==
    /\ prompt
    /\ prompt' = FALSE
    /\ cover' = TRUE
    /\ locked' = appLock
    /\ screenOn' = (session /\ ~appLock)
    /\ UNCHANGED <<active, appLock, session, fact, age, checking, lastWord>>

Unlock ==
    /\ active
    /\ locked
    /\ locked' = FALSE
    /\ cover' = FALSE
    /\ screenOn' = session
    /\ UNCHANGED <<active, appLock, session, fact, age, checking, lastWord, prompt>>

TimePasses ==
    /\ ~session
    /\ age < OldAge
    /\ age' = age + 1
    /\ UNCHANGED <<active, appLock, locked, session, cover, screenOn, fact, checking, lastWord, prompt>>

StartCheck ==
    /\ active
    /\ ~session
    /\ ~checking
    /\ Shown = "unknown"
    /\ checking' = TRUE
    /\ UNCHANGED <<active, appLock, locked, session, cover, screenOn, fact, age, lastWord, prompt>>

EndCheck(answers) ==
    /\ checking
    /\ checking' = FALSE
    /\ fact' = IF answers THEN "awake" ELSE "none"
    /\ age' = 0
    /\ lastWord' = IF answers THEN "answered" ELSE "none"
    /\ UNCHANGED <<active, appLock, locked, session, cover, screenOn, prompt>>

Next ==
    \/ Connect
    \/ \E word \in {"closed", "sleeps", "lost"} : EndSession(word)
    \/ HideTheApp
    \/ LeaveTheApp
    \/ ReturnToTheApp
    \/ ReturnAfterALongInterruption
    \/ StartPrompt
    \/ ApprovePrompt
    \/ LeaveDuringPrompt
    \/ Unlock
    \/ TimePasses
    \/ StartCheck
    \/ \E answers \in BOOLEAN : EndCheck(answers)

Spec == Init /\ [][Next]_vars

TheAppSwitcherShowsNoMac == (~active /\ ~prompt) => cover

TheScreenStaysOnOnlyForThePicture == screenOn = (session /\ ~locked)

AnInterruptionKeepsTheLockOpen == [][HideTheApp => locked' = locked]_vars

AHiddenScreenChecksNothing == checking => active

OnlyTheMacSaysThatItSleeps == fact = "asleep" => lastWord = "sleeps"

ALostSessionClaimsNothing == lastWord = "lost" => Shown = "unknown"

=============================================================================
