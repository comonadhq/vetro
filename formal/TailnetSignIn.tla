---- MODULE TailnetSignIn ----
VARIABLES page, source, surface, mapped, opened
vars == <<page, source, surface, mapped, opened>>

Pinned == {"codeA", "codeB"}
Pages == Pinned \cup {"none", "http", "local", "otherHost", "wrongPath", "query"}

Init ==
    /\ page \in Pages
    /\ source \in {"library", "nodeState"}
    /\ surface \in {"host", "client"}
    /\ mapped = "pending"
    /\ opened = "none"

MapStatus ==
    /\ source = "library"
    /\ mapped = "pending"
    /\ mapped' = IF page \in Pinned \cup {"none"} THEN page ELSE "rejected"
    /\ UNCHANGED <<page, source, surface, opened>>

PresentNodeState ==
    /\ source = "nodeState"
    /\ mapped = "pending"
    /\ mapped' = page
    /\ UNCHANGED <<page, source, surface, opened>>

OpenHost ==
    /\ surface = "host"
    /\ mapped \in Pinned
    /\ opened' = mapped
    /\ UNCHANGED <<page, source, surface, mapped>>

PresentSafari ==
    /\ surface = "client"
    /\ mapped \in Pinned
    /\ opened' = mapped
    /\ UNCHANGED <<page, source, surface, mapped>>

NewAttempt ==
    /\ page' \in Pages
    /\ source' \in {"library", "nodeState"}
    /\ surface' \in {"host", "client"}
    /\ mapped' = "pending"
    /\ opened' = "none"

Next == MapStatus \/ PresentNodeState \/ OpenHost \/ PresentSafari \/ NewAttempt
Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ page \in Pages
    /\ source \in {"library", "nodeState"}
    /\ surface \in {"host", "client"}
    /\ mapped \in Pages \cup {"pending", "rejected"}
    /\ opened \in Pages

ValidStatus ==
    source = "library" /\ mapped # "pending" =>
        mapped = (IF page \in Pinned \cup {"none"} THEN page ELSE "rejected")

OnlyPinnedPagesOpen == opened # "none" => opened \in Pinned /\ opened = page
====
