--------------------------- MODULE UnlockRequest ---------------------------
EXTENDS Integers

CONSTANTS Life, MaxAttempts, MaxRefusalLines

VARIABLES
    isLocked,
    lock,
    isOpen,
    requestLock,
    age,
    wallShift,
    hasWrongAnswer,
    attempts,
    logWorks,
    startLines,
    refusalLines,
    typings,
    lastTypingAge,
    lastTypingLock

vars == <<
    isLocked, lock, isOpen, requestLock, age, wallShift, hasWrongAnswer, attempts,
    logWorks, startLines, refusalLines, typings, lastTypingAge, lastTypingLock
>>

TypeOK ==
    /\ isLocked \in BOOLEAN
    /\ lock \in 1..2
    /\ isOpen \in BOOLEAN
    /\ requestLock \in 0..2
    /\ age \in 0..(Life + 1)
    /\ wallShift \in {-1, 0, 1}
    /\ hasWrongAnswer \in BOOLEAN
    /\ attempts \in 0..MaxAttempts
    /\ logWorks \in BOOLEAN
    /\ startLines \in 0..1
    /\ refusalLines \in 0..(MaxRefusalLines + 1)
    /\ typings \in 0..1
    /\ lastTypingAge \in 0..(Life + 1)
    /\ lastTypingLock \in 0..2

Init ==
    /\ isLocked = TRUE
    /\ lock = 1
    /\ isOpen = FALSE
    /\ requestLock = 0
    /\ age = 0
    /\ wallShift = 0
    /\ hasWrongAnswer = FALSE
    /\ attempts = 0
    /\ logWorks \in BOOLEAN
    /\ startLines = 0
    /\ refusalLines = 0
    /\ typings = 0
    /\ lastTypingAge = 0
    /\ lastTypingLock = 0

Ask ==
    /\ isLocked
    /\ attempts < MaxAttempts
    /\ isOpen' = TRUE
    /\ requestLock' = lock
    /\ age' = 0
    /\ hasWrongAnswer' = FALSE
    /\ UNCHANGED <<
        isLocked, lock, wallShift, attempts, logWorks, startLines, refusalLines, typings,
        lastTypingAge, lastTypingLock
        >>

AskInVain ==
    /\ ~isLocked \/ attempts = MaxAttempts
    /\ refusalLines' = IF refusalLines < MaxRefusalLines THEN refusalLines + 1 ELSE refusalLines
    /\ UNCHANGED <<
        isLocked, lock, isOpen, requestLock, age, wallShift, hasWrongAnswer, attempts, logWorks,
        startLines, typings, lastTypingAge, lastTypingLock
        >>

AnswerWrong ==
    /\ isOpen
    /\ attempts < MaxAttempts
    /\ isOpen' = FALSE
    /\ hasWrongAnswer' = TRUE
    /\ attempts' = attempts + 1
    /\ UNCHANGED <<
        isLocked, lock, requestLock, age, wallShift, logWorks, startLines, refusalLines, typings,
        lastTypingAge, lastTypingLock
        >>

AnswerAndType ==
    /\ isOpen
    /\ isLocked
    /\ typings = 0
    /\ attempts < MaxAttempts
    /\ age <= Life
    /\ logWorks
    /\ isOpen' = FALSE
    /\ attempts' = attempts + 1
    /\ startLines' = startLines + 1
    /\ typings' = typings + 1
    /\ lastTypingAge' = age
    /\ lastTypingLock' = requestLock
    /\ UNCHANGED <<
        isLocked, lock, requestLock, age, wallShift, hasWrongAnswer, logWorks, refusalLines
        >>

UnlockAtTheMac ==
    /\ isLocked
    /\ isLocked' = FALSE
    /\ isOpen' = FALSE
    /\ UNCHANGED <<
        lock, requestLock, age, wallShift, hasWrongAnswer, attempts, logWorks, startLines,
        refusalLines, typings, lastTypingAge, lastTypingLock
        >>

LockAgain ==
    /\ ~isLocked
    /\ lock = 1
    /\ typings = 0
    /\ isLocked' = TRUE
    /\ lock' = 2
    /\ UNCHANGED <<
        isOpen, requestLock, age, wallShift, hasWrongAnswer, attempts, logWorks, startLines,
        refusalLines, typings, lastTypingAge, lastTypingLock
        >>

PassTime ==
    /\ isOpen
    /\ age <= Life
    /\ age' = age + 1
    /\ UNCHANGED <<
        isLocked, lock, isOpen, requestLock, wallShift, hasWrongAnswer, attempts, logWorks,
        startLines, refusalLines, typings, lastTypingAge, lastTypingLock
        >>

SetTheClockOfTheMac ==
    /\ wallShift' \in {-1, 0, 1}
    /\ UNCHANGED <<
        isLocked, lock, isOpen, requestLock, age, hasWrongAnswer, attempts, logWorks, startLines,
        refusalLines, typings, lastTypingAge, lastTypingLock
        >>

Next ==
    \/ Ask
    \/ AskInVain
    \/ AnswerWrong
    \/ AnswerAndType
    \/ UnlockAtTheMac
    \/ LockAgain
    \/ PassTime
    \/ SetTheClockOfTheMac

Spec == Init /\ [][Next]_vars

NothingTypedAfterTheLife == typings > 0 => lastTypingAge <= Life

NothingTypedInALaterLock == typings > 0 => lastTypingLock = lock

EachTypingHasALineBefore == typings <= startLines

AWrongAnswerEndsTheRequest == hasWrongAnswer => ~isOpen

AFloodWritesFewLines == refusalLines <= MaxRefusalLines

=============================================================================
