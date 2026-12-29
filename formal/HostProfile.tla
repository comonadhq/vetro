---- MODULE HostProfile ----
VARIABLES purpose, profile, pairedUpgrade, hasKeychainRule, stage, signer, ran

vars == <<purpose, profile, pairedUpgrade, hasKeychainRule, stage, signer, ran>>

TypeOK ==
    /\ purpose \in {"release", "rc9", "test"}
    /\ profile \in {"none", "good", "bad"}
    /\ pairedUpgrade \in BOOLEAN
    /\ hasKeychainRule \in BOOLEAN
    /\ stage \in {"start", "checked", "built", "signed", "started", "published", "kept", "refused"}
    /\ signer \in {"nobody", "release", "older"}
    /\ ran \in BOOLEAN

Init ==
    /\ purpose \in {"release", "rc9", "test"}
    /\ profile \in {"none", "good", "bad"}
    /\ pairedUpgrade \in BOOLEAN
    /\ hasKeychainRule \in BOOLEAN
    /\ stage = "start"
    /\ signer = "nobody"
    /\ ran = FALSE

CheckProfile ==
    /\ stage = "start"
    /\ LET isRefused == IF purpose = "rc9" THEN profile # "none"
                       ELSE profile # "good" \/ (purpose = "release" /\ ~pairedUpgrade)
       IN stage' = IF isRefused THEN "refused" ELSE "checked"
    /\ UNCHANGED <<purpose, profile, pairedUpgrade, hasKeychainRule, signer, ran>>

BuildApp ==
    /\ stage = "checked"
    /\ LET losesPairings == profile # "none" /\ ~hasKeychainRule
       IN stage' = IF losesPairings THEN "refused" ELSE "built"
    /\ UNCHANGED <<purpose, profile, pairedUpgrade, hasKeychainRule, signer, ran>>

SignApp ==
    /\ stage = "built"
    /\ signer' \in {"release", "older"}
    /\ LET isRefused == profile # "none" /\ signer' # "release"
       IN stage' = IF isRefused THEN "refused" ELSE "signed"
    /\ UNCHANGED <<purpose, profile, pairedUpgrade, hasKeychainRule, ran>>

StartApp ==
    /\ stage = "signed"
    /\ ran' \in BOOLEAN
    /\ stage' = IF ran' THEN "started" ELSE "refused"
    /\ UNCHANGED <<purpose, profile, pairedUpgrade, hasKeychainRule, signer>>

Finish ==
    /\ stage = "started"
    /\ stage' = IF purpose = "test" THEN "kept" ELSE "published"
    /\ UNCHANGED <<purpose, profile, pairedUpgrade, hasKeychainRule, signer, ran>>

Next == CheckProfile \/ BuildApp \/ SignApp \/ StartApp \/ Finish \/ UNCHANGED vars

Spec == Init /\ [][Next]_vars

IsSigned == stage \in {"signed", "started", "published", "kept"}

ABadProfileIsNeverSigned == IsSigned => profile # "bad"

AProfileNeverLosesAPairing == IsSigned /\ profile # "none" => hasKeychainRule

TheProfileListsTheSigner == IsSigned /\ profile # "none" => signer = "release"

OnlyAnAppThatRanLeaves == stage \in {"published", "kept"} => ran

OnlyVerifiedUpgradesShip ==
    stage = "published" =>
        \/ (purpose = "rc9" /\ profile = "none")
        \/ (purpose = "release" /\ pairedUpgrade /\ profile = "good")
====
