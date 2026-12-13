---- MODULE CloudflaredBinary ----
VARIABLES source, file, phase, command
vars == <<source, file, phase, command>>

Files == {"valid", "link", "foreign", "public", "wrongDigest", "unsigned"}
Sources == {"bundle", "cache", "archive"}
Commands == {"tunnel", "login", "create", "route", "retry"}

Init ==
    /\ source \in Sources
    /\ file \in IF source = "archive" THEN Files \cup {"badArchive"} ELSE Files
    /\ phase = IF source = "archive" THEN "staged" ELSE "pending"
    /\ command \in {"tunnel", "login"}

Publish ==
    /\ phase = "staged"
    /\ file \in {"valid", "public"}
    /\ file' = IF file = "public" THEN "valid" ELSE file
    /\ source' = "cache"
    /\ phase' = "published"
    /\ UNCHANGED command

Resolve ==
    /\ phase \in {"pending", "published"}
    /\ file \notin {"link", "foreign"}
    /\ file # "public" \/ source = "cache"
    /\ file # "wrongDigest"
    /\ file # "unsigned"
    /\ file' = IF file = "public" /\ source = "cache" THEN "valid" ELSE file
    /\ phase' = "checked"
    /\ UNCHANGED <<source, command>>

Launch ==
    /\ phase = "checked"
    /\ phase' = "launched"
    /\ UNCHANGED <<source, file, command>>

NextCommand ==
    /\ phase = "launched"
    /\ command \in {"login", "create", "route"}
    /\ command' = CASE command = "login" -> "create"
                     [] command = "create" -> "route"
                     [] OTHER -> "retry"
    /\ file' \in Files
    /\ phase' = "pending"
    /\ UNCHANGED source

Next == Publish \/ Resolve \/ Launch \/ NextCommand \/ UNCHANGED vars
Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ source \in Sources
    /\ file \in Files \cup {"badArchive"}
    /\ phase \in {"pending", "staged", "published", "checked", "launched"}
    /\ command \in Commands

OnlyVerifiedInstalls == phase = "published" => source = "cache" /\ file = "valid"
OnlyVerifiedLaunches == phase = "launched" => source # "archive" /\ file = "valid"
====
