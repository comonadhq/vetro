---- MODULE CloudflareSignInCleanup ----

VARIABLES
    app,
    signIn,
    program,
    folder,
    locked,
    secret

vars == <<app, signIn, program, folder, locked, secret>>

TypeOK ==
    /\ app \in {"off", "on"}
    /\ signIn \in {"idle", "runs", "ends"}
    /\ program \in {"none", "runs"}
    /\ folder \in {"none", "present"}
    /\ locked \in BOOLEAN
    /\ secret \in BOOLEAN

Init ==
    /\ app = "on"
    /\ signIn = "idle"
    /\ program = "none"
    /\ folder = "none"
    /\ locked = FALSE
    /\ secret = FALSE

StartSignIn ==
    /\ app = "on"
    /\ signIn = "idle"
    /\ signIn' = "runs"
    /\ program' = "runs"
    /\ folder' = "present"
    /\ locked' = TRUE
    /\ UNCHANGED <<app, secret>>

WriteSecret ==
    /\ program = "runs"
    /\ folder' = "present"
    /\ secret' = TRUE
    /\ UNCHANGED <<app, signIn, program, locked>>

EndProgram ==
    /\ program = "runs"
    /\ program' = "none"
    /\ UNCHANGED <<app, signIn, folder, locked, secret>>

EndSignIn ==
    /\ signIn = "runs"
    /\ signIn' = "ends"
    /\ UNCHANGED <<app, program, folder, locked, secret>>

RemoveFolder ==
    /\ signIn = "ends"
    /\ program = "none"
    /\ signIn' = "idle"
    /\ folder' = "none"
    /\ locked' = FALSE
    /\ secret' = FALSE
    /\ UNCHANGED <<app, program>>

Crash ==
    /\ app = "on"
    /\ app' = "off"
    /\ signIn' = "idle"
    /\ locked' = FALSE
    /\ UNCHANGED <<program, folder, secret>>

StartApp ==
    /\ app = "off"
    /\ program = "none"
    /\ app' = "on"
    /\ folder' = "none"
    /\ secret' = FALSE
    /\ UNCHANGED <<signIn, program, locked>>

StartSecondCopy ==
    /\ app = "on"
    /\ folder' = IF locked THEN folder ELSE "none"
    /\ secret' = IF locked THEN secret ELSE FALSE
    /\ UNCHANGED <<app, signIn, program, locked>>

Next ==
    \/ StartSignIn
    \/ WriteSecret
    \/ EndProgram
    \/ EndSignIn
    \/ RemoveFolder
    \/ Crash
    \/ StartApp
    \/ StartSecondCopy

Spec == Init /\ [][Next]_vars

NoSecretStaysAfterASignIn ==
    (app = "on" /\ signIn = "idle") => ~secret

ARunningSignInKeepsItsFolder ==
    signIn = "runs" => folder = "present"

====
