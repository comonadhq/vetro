---- MODULE HostBootstrapKeychainIsolation ----
EXTENDS FiniteSets

Stores == {"identity", "tailnet", "peers", "revokeMarks", "cloudflare"}
Backends == {"none", "stub", "system"}

VARIABLES
    mode,
    storeBackend

vars == <<mode, storeBackend>>

EvaluatedStores == {s \in Stores : storeBackend[s] /= "none"}
SystemKeychainTouched == {s \in Stores : storeBackend[s] = "system"}
CloudflareDraftSource == storeBackend["cloudflare"]

TypeOK ==
    /\ mode \in {"idle", "test", "liveStubbed"}
    /\ storeBackend \in [Stores -> Backends]

Init ==
    /\ mode = "idle"
    /\ storeBackend = [s \in Stores |-> "none"]

BootstrapUnderTests ==
    /\ mode = "idle"
    /\ mode' = "test"
    /\ storeBackend' = [s \in Stores |-> "none"]

BootstrapLiveWithStubs ==
    /\ mode = "idle"
    /\ mode' = "liveStubbed"
    /\ storeBackend' = [s \in Stores |-> "stub"]

Stutter ==
    /\ mode /= "idle"
    /\ UNCHANGED vars

Next ==
    \/ BootstrapUnderTests
    \/ BootstrapLiveWithStubs
    \/ Stutter

Spec == Init /\ [][Next]_vars

TestBootstrapNeverTouchesSystemKeychain ==
    mode = "test" =>
        /\ EvaluatedStores = {}
        /\ SystemKeychainTouched = {}
        /\ CloudflareDraftSource = "none"

LiveStubBootstrapNeverTouchesSystemKeychain ==
    mode = "liveStubbed" =>
        /\ EvaluatedStores = Stores
        /\ SystemKeychainTouched = {}
        /\ CloudflareDraftSource = "stub"

====
