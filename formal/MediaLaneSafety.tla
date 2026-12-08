--------------------------- MODULE MediaLaneSafety ---------------------------
EXTENDS Integers, Sequences, FiniteSets

(*
 * Finite safety and liveness model for Vetro B05/S2:
 * 1) Single-point encryption after MediaLaneQueues dequeue preserves
 *    ChaCha20-Poly1305 write nonces across pre-encryption video and audio drops.
 * 2) Independent bounded media lanes (1-slot video keyframe latch, bounded audio
 *    ring, zero-drop bulk FIFO) prevent audio/bulk from evicting keyframes.
 * 3) Bulk file drop obeys contiguous prefix delivery, Host credit window bounds,
 *    Session-bound write authority (View-Only / revocation cleanup), and
 *    digest-verified exclusive Downloads commit.
 * 4) System audio streams and plays only while requested, foreground, and within
 *    an active foreground lease.
 * 5) Control delivery remains live even while bulk transfer is stalled.
 *)

SessionIDs == {1, 2}
Transports == {"dualWSS", "quic"}
ClientActivities == {"foreground", "background", "privacyLocked"}
VideoSlots == {"none", "keyframe", "delta"}
VideoLatches == {"streaming", "keyframeQueued", "needsKeyframe"}
FilePhases == {"idle", "receiving"}

AudioMaxPackets == 2
BulkMaxFrames == 2
FileTotalChunks == 2
CreditWindow == 1
MaxWrites == 3
DestSlots == 1..2

ServiceLane(idx) ==
    IF idx = 0 THEN "audio"
    ELSE IF idx = 1 THEN "video"
    ELSE IF idx = 2 THEN "audio"
    ELSE "bulk"

Min(a, b) == IF a < b THEN a ELSE b

VARIABLES
    transport,
    activeSession,
    viewOnly,
    videoSlot,
    keyframeEvicted,
    videoLatch,
    audioQueue,
    bulkQueue,
    serviceCursor,
    mediaNonce,
    mediaWrites,
    mediaWriter,
    controlOwnerSession,
    deliveredStaleControl,
    filePhase,
    fileOwnerSession,
    creditLimit,
    sentChunks,
    stagedChunks,
    digestValid,
    stagingPresent,
    destOccupied,
    committedInvalidDigest,
    overwroteExisting,
    audioRequested,
    clientActivity,
    foregroundLeaseAlive,
    hostAudioActive,
    clientAudioPlaying

vars == <<
    transport,
    activeSession,
    viewOnly,
    videoSlot,
    keyframeEvicted,
    videoLatch,
    audioQueue,
    bulkQueue,
    serviceCursor,
    mediaNonce,
    mediaWrites,
    mediaWriter,
    controlOwnerSession,
    deliveredStaleControl,
    filePhase,
    fileOwnerSession,
    creditLimit,
    sentChunks,
    stagedChunks,
    digestValid,
    stagingPresent,
    destOccupied,
    committedInvalidDigest,
    overwroteExisting,
    audioRequested,
    clientActivity,
    foregroundLeaseAlive,
    hostAudioActive,
    clientAudioPlaying
>>

TypeOK ==
    /\ transport \in Transports
    /\ activeSession \in ({0} \cup SessionIDs)
    /\ viewOnly \in BOOLEAN
    /\ videoSlot \in VideoSlots
    /\ keyframeEvicted \in BOOLEAN
    /\ videoLatch \in VideoLatches
    /\ audioQueue \in 0..(AudioMaxPackets + 1)
    /\ Len(bulkQueue) \in 0..(BulkMaxFrames + 1)
    /\ \A i \in 1..Len(bulkQueue) : bulkQueue[i] \in 1..FileTotalChunks
    /\ serviceCursor \in 0..3
    /\ mediaNonce \in 0..MaxWrites
    /\ mediaWrites \in 0..MaxWrites
    /\ mediaWriter \in {"idle", "bulkStalled"}
    /\ controlOwnerSession \in ({0} \cup SessionIDs)
    /\ deliveredStaleControl \in BOOLEAN
    /\ filePhase \in FilePhases
    /\ fileOwnerSession \in ({0} \cup SessionIDs)
    /\ creditLimit \in 0..FileTotalChunks
    /\ sentChunks \in 0..FileTotalChunks
    /\ stagedChunks \in 0..FileTotalChunks
    /\ digestValid \in BOOLEAN
    /\ stagingPresent \in BOOLEAN
    /\ destOccupied \subseteq DestSlots
    /\ committedInvalidDigest \in BOOLEAN
    /\ overwroteExisting \in BOOLEAN
    /\ audioRequested \in BOOLEAN
    /\ clientActivity \in ClientActivities
    /\ foregroundLeaseAlive \in BOOLEAN
    /\ hostAudioActive \in BOOLEAN
    /\ clientAudioPlaying \in BOOLEAN

Init ==
    /\ transport \in Transports
    /\ activeSession = 0
    /\ viewOnly = FALSE
    /\ videoSlot = "none"
    /\ keyframeEvicted = FALSE
    /\ videoLatch = "streaming"
    /\ audioQueue = 0
    /\ bulkQueue = << >>
    /\ serviceCursor = 0
    /\ mediaNonce = 0
    /\ mediaWrites = 0
    /\ mediaWriter = "idle"
    /\ controlOwnerSession = 0
    /\ deliveredStaleControl = FALSE
    /\ filePhase = "idle"
    /\ fileOwnerSession = 0
    /\ creditLimit = 0
    /\ sentChunks = 0
    /\ stagedChunks = 0
    /\ digestValid = TRUE
    /\ stagingPresent = FALSE
    /\ destOccupied = {1}
    /\ committedInvalidDigest = FALSE
    /\ overwroteExisting = FALSE
    /\ audioRequested = FALSE
    /\ clientActivity = "foreground"
    /\ foregroundLeaseAlive = FALSE
    /\ hostAudioActive = FALSE
    /\ clientAudioPlaying = FALSE

LaneHasWork(lane) ==
    CASE lane = "video" -> videoSlot # "none"
      [] lane = "audio" -> audioQueue > 0
      [] lane = "bulk"  -> Len(bulkQueue) > 0

PickLaneIndex ==
    LET i0 == serviceCursor
        i1 == (serviceCursor + 1) % 4
        i2 == (serviceCursor + 2) % 4
        i3 == (serviceCursor + 3) % 4
    IN IF LaneHasWork(ServiceLane(i0)) THEN i0
       ELSE IF LaneHasWork(ServiceLane(i1)) THEN i1
       ELSE IF LaneHasWork(ServiceLane(i2)) THEN i2
       ELSE IF LaneHasWork(ServiceLane(i3)) THEN i3
       ELSE -1

AudioAllowed(sess, req, act, lease) ==
    sess # 0 /\ req /\ act = "foreground" /\ lease

ConnectSession(s) ==
    /\ s \in SessionIDs
    /\ activeSession # s
    /\ activeSession' = s
    /\ UNCHANGED keyframeEvicted
    /\ filePhase' = "idle"
    /\ fileOwnerSession' = 0
    /\ creditLimit' = 0
    /\ sentChunks' = 0
    /\ stagedChunks' = 0
    /\ stagingPresent' = FALSE
    /\ bulkQueue' = << >>
    /\ audioQueue' = 0
    /\ hostAudioActive' = FALSE
    /\ clientAudioPlaying' = FALSE
    /\ foregroundLeaseAlive' = (clientActivity = "foreground")
    /\ mediaWriter' = "idle"
    /\ controlOwnerSession' = 0
    /\ UNCHANGED <<
        transport, viewOnly, videoSlot, videoLatch, serviceCursor, mediaNonce, mediaWrites,
        deliveredStaleControl, digestValid, destOccupied,
        committedInvalidDigest, overwroteExisting, audioRequested, clientActivity
        >>

DisconnectSession ==
    /\ activeSession # 0
    /\ activeSession' = 0
    /\ UNCHANGED keyframeEvicted
    /\ filePhase' = "idle"
    /\ fileOwnerSession' = 0
    /\ creditLimit' = 0
    /\ sentChunks' = 0
    /\ stagedChunks' = 0
    /\ stagingPresent' = FALSE
    /\ bulkQueue' = << >>
    /\ audioQueue' = 0
    /\ hostAudioActive' = FALSE
    /\ clientAudioPlaying' = FALSE
    /\ foregroundLeaseAlive' = FALSE
    /\ mediaWriter' = "idle"
    /\ controlOwnerSession' = 0
    /\ UNCHANGED <<
        transport, viewOnly, videoSlot, videoLatch, serviceCursor, mediaNonce, mediaWrites,
        deliveredStaleControl, digestValid, destOccupied,
        committedInvalidDigest, overwroteExisting, audioRequested, clientActivity
        >>

ToggleViewOnly ==
    /\ viewOnly' = ~viewOnly
    /\ UNCHANGED keyframeEvicted
    /\ IF ~viewOnly
       THEN /\ filePhase' = "idle"
            /\ fileOwnerSession' = 0
            /\ creditLimit' = 0
            /\ sentChunks' = 0
            /\ stagedChunks' = 0
            /\ stagingPresent' = FALSE
            /\ bulkQueue' = << >>
       ELSE UNCHANGED <<filePhase, fileOwnerSession, creditLimit, sentChunks, stagedChunks, stagingPresent, bulkQueue>>
    /\ UNCHANGED <<
        transport, activeSession, videoSlot, videoLatch, audioQueue, serviceCursor,
        mediaNonce, mediaWrites, mediaWriter, controlOwnerSession, deliveredStaleControl, digestValid,
        destOccupied, committedInvalidDigest, overwroteExisting,
        audioRequested, clientActivity, foregroundLeaseAlive, hostAudioActive, clientAudioPlaying
        >>

EnqueueVideoKeyframe ==
    /\ activeSession # 0
    /\ UNCHANGED keyframeEvicted
    /\ videoSlot' = "keyframe"
    /\ videoLatch' = "keyframeQueued"
    /\ UNCHANGED <<
        transport, activeSession, viewOnly, audioQueue, bulkQueue, serviceCursor,
        mediaNonce, mediaWrites, mediaWriter, controlOwnerSession, deliveredStaleControl,
        filePhase, fileOwnerSession, creditLimit, sentChunks, stagedChunks,
        digestValid, stagingPresent, destOccupied, committedInvalidDigest, overwroteExisting,
        audioRequested, clientActivity, foregroundLeaseAlive, hostAudioActive, clientAudioPlaying
        >>

EnqueueVideoDelta ==
    /\ activeSession # 0
    /\ UNCHANGED keyframeEvicted
    /\ IF videoLatch = "streaming" /\ videoSlot = "none"
       THEN /\ videoSlot' = "delta"
            /\ videoLatch' = "streaming"
       ELSE IF videoLatch = "streaming" /\ videoSlot # "none"
       THEN /\ videoSlot' = "none"
            /\ videoLatch' = "needsKeyframe"
       ELSE /\ videoSlot' = videoSlot
            /\ videoLatch' = "needsKeyframe"
    /\ UNCHANGED <<
        transport, activeSession, viewOnly, audioQueue, bulkQueue, serviceCursor,
        mediaNonce, mediaWrites, mediaWriter, controlOwnerSession, deliveredStaleControl,
        filePhase, fileOwnerSession, creditLimit, sentChunks, stagedChunks,
        digestValid, stagingPresent, destOccupied, committedInvalidDigest, overwroteExisting,
        audioRequested, clientActivity, foregroundLeaseAlive, hostAudioActive, clientAudioPlaying
        >>

EnqueueAudio ==
    /\ hostAudioActive
    /\ videoSlot' = videoSlot
    /\ keyframeEvicted' = (keyframeEvicted \/ (videoSlot = "keyframe" /\ videoSlot' # "keyframe"))
    /\ audioQueue' = IF audioQueue < AudioMaxPackets THEN audioQueue + 1 ELSE AudioMaxPackets
    /\ UNCHANGED <<
        transport, activeSession, viewOnly, videoLatch, bulkQueue, serviceCursor,
        mediaNonce, mediaWrites, mediaWriter, controlOwnerSession, deliveredStaleControl,
        filePhase, fileOwnerSession, creditLimit, sentChunks, stagedChunks,
        digestValid, stagingPresent, destOccupied, committedInvalidDigest, overwroteExisting,
        audioRequested, clientActivity, foregroundLeaseAlive, hostAudioActive, clientAudioPlaying
        >>

FlushAudio ==
    /\ audioQueue > 0
    /\ videoSlot' = videoSlot
    /\ keyframeEvicted' = (keyframeEvicted \/ (videoSlot = "keyframe" /\ videoSlot' # "keyframe"))
    /\ audioQueue' = 0
    /\ UNCHANGED <<
        transport, activeSession, viewOnly, videoLatch, bulkQueue, serviceCursor,
        mediaNonce, mediaWrites, mediaWriter, controlOwnerSession, deliveredStaleControl,
        filePhase, fileOwnerSession, creditLimit, sentChunks, stagedChunks,
        digestValid, stagingPresent, destOccupied, committedInvalidDigest, overwroteExisting,
        audioRequested, clientActivity, foregroundLeaseAlive, hostAudioActive, clientAudioPlaying
        >>

StartFileOffer ==
    /\ activeSession # 0
    /\ ~viewOnly
    /\ filePhase = "idle"
    /\ destOccupied # DestSlots
    /\ UNCHANGED keyframeEvicted
    /\ \E valid \in BOOLEAN :
        /\ filePhase' = "receiving"
        /\ fileOwnerSession' = activeSession
        /\ creditLimit' = Min(FileTotalChunks, CreditWindow)
        /\ sentChunks' = 0
        /\ stagedChunks' = 0
        /\ digestValid' = valid
        /\ stagingPresent' = TRUE
        /\ bulkQueue' = << >>
    /\ UNCHANGED <<
        transport, activeSession, viewOnly, videoSlot, videoLatch, audioQueue, serviceCursor,
        mediaNonce, mediaWrites, mediaWriter, controlOwnerSession, deliveredStaleControl,
        destOccupied, committedInvalidDigest, overwroteExisting,
        audioRequested, clientActivity, foregroundLeaseAlive, hostAudioActive, clientAudioPlaying
        >>

EnqueueBulkChunk ==
    /\ activeSession # 0
    /\ ~viewOnly
    /\ filePhase = "receiving"
    /\ fileOwnerSession = activeSession
    /\ sentChunks < creditLimit
    /\ sentChunks < FileTotalChunks
    /\ Len(bulkQueue) < BulkMaxFrames
    /\ videoSlot' = videoSlot
    /\ keyframeEvicted' = (keyframeEvicted \/ (videoSlot = "keyframe" /\ videoSlot' # "keyframe"))
    /\ sentChunks' = sentChunks + 1
    /\ bulkQueue' = Append(bulkQueue, sentChunks + 1)
    /\ UNCHANGED <<
        transport, activeSession, viewOnly, videoLatch, audioQueue, serviceCursor,
        mediaNonce, mediaWrites, mediaWriter, controlOwnerSession, deliveredStaleControl,
        filePhase, fileOwnerSession, creditLimit, stagedChunks, digestValid,
        stagingPresent, destOccupied, committedInvalidDigest, overwroteExisting,
        audioRequested, clientActivity, foregroundLeaseAlive, hostAudioActive, clientAudioPlaying
        >>

WriteOneMediaFrame ==
    /\ activeSession # 0
    /\ mediaWriter = "idle"
    /\ mediaWrites < MaxWrites
    /\ UNCHANGED keyframeEvicted
    /\ LET idx == PickLaneIndex
       IN /\ idx # -1
          /\ LET lane == ServiceLane(idx)
             IN /\ serviceCursor' = (idx + 1) % 4
                /\ mediaNonce' = mediaNonce + 1
                /\ mediaWrites' = mediaWrites + 1
                /\ CASE lane = "video" ->
                        /\ videoSlot' = "none"
                        /\ videoLatch' = IF videoSlot = "keyframe" /\ videoLatch = "keyframeQueued"
                                         THEN "streaming"
                                         ELSE videoLatch
                        /\ UNCHANGED <<audioQueue, bulkQueue, stagedChunks, creditLimit>>
                     [] lane = "audio" ->
                        /\ audioQueue' = audioQueue - 1
                        /\ UNCHANGED <<videoSlot, videoLatch, bulkQueue, stagedChunks, creditLimit>>
                     [] lane = "bulk" ->
                        /\ LET chunk == Head(bulkQueue)
                           IN /\ bulkQueue' = Tail(bulkQueue)
                              /\ IF filePhase = "receiving" /\ fileOwnerSession = activeSession /\ ~viewOnly /\ chunk = stagedChunks + 1
                                 THEN /\ stagedChunks' = chunk
                                      /\ creditLimit' = Min(FileTotalChunks, chunk + CreditWindow)
                                 ELSE UNCHANGED <<stagedChunks, creditLimit>>
                        /\ UNCHANGED <<videoSlot, videoLatch, audioQueue>>
    /\ UNCHANGED <<
        transport, activeSession, viewOnly, mediaWriter, controlOwnerSession, deliveredStaleControl,
        filePhase, fileOwnerSession, sentChunks, digestValid, stagingPresent,
        destOccupied, committedInvalidDigest, overwroteExisting,
        audioRequested, clientActivity, foregroundLeaseAlive, hostAudioActive, clientAudioPlaying
        >>

CompleteAndCommitFile ==
    /\ activeSession # 0
    /\ ~viewOnly
    /\ filePhase = "receiving"
    /\ fileOwnerSession = activeSession
    /\ stagedChunks = FileTotalChunks
    /\ Len(bulkQueue) = 0
    /\ destOccupied # DestSlots
    /\ UNCHANGED keyframeEvicted
    /\ LET didCommit == digestValid
           targetSlot == IF 1 \notin destOccupied THEN 1 ELSE CHOOSE s \in DestSlots : s \notin destOccupied
       IN /\ filePhase' = "idle"
          /\ fileOwnerSession' = 0
          /\ creditLimit' = 0
          /\ sentChunks' = 0
          /\ stagedChunks' = 0
          /\ stagingPresent' = FALSE
          /\ destOccupied' = IF didCommit THEN destOccupied \cup {targetSlot} ELSE destOccupied
          /\ committedInvalidDigest' = (committedInvalidDigest \/ (didCommit /\ ~digestValid))
          /\ overwroteExisting' = (overwroteExisting \/ (didCommit /\ targetSlot \in destOccupied))
    /\ UNCHANGED <<
        transport, activeSession, viewOnly, videoSlot, videoLatch, audioQueue, bulkQueue, serviceCursor,
        mediaNonce, mediaWrites, mediaWriter, controlOwnerSession, deliveredStaleControl, digestValid,
        audioRequested, clientActivity, foregroundLeaseAlive, hostAudioActive, clientAudioPlaying
        >>

CancelOrTimeoutFile ==
    /\ filePhase = "receiving"
    /\ UNCHANGED keyframeEvicted
    /\ filePhase' = "idle"
    /\ fileOwnerSession' = 0
    /\ creditLimit' = 0
    /\ sentChunks' = 0
    /\ stagedChunks' = 0
    /\ stagingPresent' = FALSE
    /\ bulkQueue' = << >>
    /\ UNCHANGED <<
        transport, activeSession, viewOnly, videoSlot, videoLatch, audioQueue, serviceCursor,
        mediaNonce, mediaWrites, mediaWriter, controlOwnerSession, deliveredStaleControl,
        digestValid, destOccupied, committedInvalidDigest, overwroteExisting,
        audioRequested, clientActivity, foregroundLeaseAlive, hostAudioActive, clientAudioPlaying
        >>

SetAudioRequested(req) ==
    /\ req \in BOOLEAN
    /\ req # audioRequested
    /\ UNCHANGED keyframeEvicted
    /\ audioRequested' = req
    /\ LET allowed == AudioAllowed(activeSession, req, clientActivity, foregroundLeaseAlive)
       IN /\ hostAudioActive' = allowed
          /\ clientAudioPlaying' = allowed
          /\ audioQueue' = IF allowed THEN audioQueue ELSE 0
    /\ UNCHANGED <<
        transport, activeSession, viewOnly, videoSlot, videoLatch, bulkQueue, serviceCursor,
        mediaNonce, mediaWrites, mediaWriter, controlOwnerSession, deliveredStaleControl,
        filePhase, fileOwnerSession, creditLimit, sentChunks, stagedChunks,
        digestValid, stagingPresent, destOccupied, committedInvalidDigest, overwroteExisting,
        clientActivity, foregroundLeaseAlive
        >>

ChangeClientActivity(act) ==
    /\ act \in ClientActivities
    /\ act # clientActivity
    /\ UNCHANGED keyframeEvicted
    /\ clientActivity' = act
    /\ LET nextLease == (activeSession # 0 /\ act = "foreground")
           allowed == AudioAllowed(activeSession, audioRequested, act, nextLease)
       IN /\ foregroundLeaseAlive' = nextLease
          /\ hostAudioActive' = allowed
          /\ clientAudioPlaying' = allowed
          /\ audioQueue' = IF allowed THEN audioQueue ELSE 0
    /\ UNCHANGED <<
        transport, activeSession, viewOnly, videoSlot, videoLatch, bulkQueue, serviceCursor,
        mediaNonce, mediaWrites, mediaWriter, controlOwnerSession, deliveredStaleControl,
        filePhase, fileOwnerSession, creditLimit, sentChunks, stagedChunks,
        digestValid, stagingPresent, destOccupied, committedInvalidDigest, overwroteExisting,
        audioRequested
        >>

ExpireForegroundLease ==
    /\ foregroundLeaseAlive
    /\ UNCHANGED keyframeEvicted
    /\ foregroundLeaseAlive' = FALSE
    /\ hostAudioActive' = FALSE
    /\ clientAudioPlaying' = FALSE
    /\ audioQueue' = 0
    /\ UNCHANGED <<
        transport, activeSession, viewOnly, videoSlot, videoLatch, bulkQueue, serviceCursor,
        mediaNonce, mediaWrites, mediaWriter, controlOwnerSession, deliveredStaleControl,
        filePhase, fileOwnerSession, creditLimit, sentChunks, stagedChunks,
        digestValid, stagingPresent, destOccupied, committedInvalidDigest, overwroteExisting,
        audioRequested, clientActivity
        >>

RaiseControlFrame ==
    /\ activeSession # 0
    /\ controlOwnerSession = 0
    /\ UNCHANGED keyframeEvicted
    /\ controlOwnerSession' = activeSession
    /\ UNCHANGED <<
        transport, activeSession, viewOnly, videoSlot, videoLatch, audioQueue, bulkQueue, serviceCursor,
        mediaNonce, mediaWrites, mediaWriter, deliveredStaleControl,
        filePhase, fileOwnerSession, creditLimit, sentChunks, stagedChunks,
        digestValid, stagingPresent, destOccupied, committedInvalidDigest, overwroteExisting,
        audioRequested, clientActivity, foregroundLeaseAlive, hostAudioActive, clientAudioPlaying
        >>

DeliverControlFrame ==
    /\ activeSession # 0
    /\ controlOwnerSession # 0
    /\ (transport = "dualWSS" \/ mediaWriter = "idle")
    /\ UNCHANGED keyframeEvicted
    /\ deliveredStaleControl' = (deliveredStaleControl \/ controlOwnerSession # activeSession)
    /\ controlOwnerSession' = 0
    /\ UNCHANGED <<
        transport, activeSession, viewOnly, videoSlot, videoLatch, audioQueue, bulkQueue, serviceCursor,
        mediaNonce, mediaWrites, mediaWriter,
        filePhase, fileOwnerSession, creditLimit, sentChunks, stagedChunks,
        digestValid, stagingPresent, destOccupied, committedInvalidDigest, overwroteExisting,
        audioRequested, clientActivity, foregroundLeaseAlive, hostAudioActive, clientAudioPlaying
        >>

StallBulkWriter ==
    /\ activeSession # 0
    /\ mediaWriter = "idle"
    /\ Len(bulkQueue) > 0
    /\ UNCHANGED keyframeEvicted
    /\ mediaWriter' = "bulkStalled"
    /\ UNCHANGED <<
        transport, activeSession, viewOnly, videoSlot, videoLatch, audioQueue, bulkQueue, serviceCursor,
        mediaNonce, mediaWrites, controlOwnerSession, deliveredStaleControl,
        filePhase, fileOwnerSession, creditLimit, sentChunks, stagedChunks,
        digestValid, stagingPresent, destOccupied, committedInvalidDigest, overwroteExisting,
        audioRequested, clientActivity, foregroundLeaseAlive, hostAudioActive, clientAudioPlaying
        >>

ClearBulkWriterStall ==
    /\ mediaWriter = "bulkStalled"
    /\ UNCHANGED keyframeEvicted
    /\ mediaWriter' = "idle"
    /\ UNCHANGED <<
        transport, activeSession, viewOnly, videoSlot, videoLatch, audioQueue, bulkQueue, serviceCursor,
        mediaNonce, mediaWrites, controlOwnerSession, deliveredStaleControl,
        filePhase, fileOwnerSession, creditLimit, sentChunks, stagedChunks,
        digestValid, stagingPresent, destOccupied, committedInvalidDigest, overwroteExisting,
        audioRequested, clientActivity, foregroundLeaseAlive, hostAudioActive, clientAudioPlaying
        >>

TimeoutStalledQuicWriter ==
    /\ transport = "quic"
    /\ activeSession # 0
    /\ mediaWriter = "bulkStalled"
    /\ activeSession' = 0
    /\ UNCHANGED keyframeEvicted
    /\ filePhase' = "idle"
    /\ fileOwnerSession' = 0
    /\ creditLimit' = 0
    /\ sentChunks' = 0
    /\ stagedChunks' = 0
    /\ stagingPresent' = FALSE
    /\ bulkQueue' = << >>
    /\ audioQueue' = 0
    /\ hostAudioActive' = FALSE
    /\ clientAudioPlaying' = FALSE
    /\ foregroundLeaseAlive' = FALSE
    /\ mediaWriter' = "idle"
    /\ controlOwnerSession' = 0
    /\ UNCHANGED <<
        transport, viewOnly, videoSlot, videoLatch, serviceCursor, mediaNonce, mediaWrites,
        deliveredStaleControl, digestValid, destOccupied,
        committedInvalidDigest, overwroteExisting, audioRequested, clientActivity
        >>

Next ==
    \/ \E s \in SessionIDs : ConnectSession(s)
    \/ DisconnectSession
    \/ ToggleViewOnly
    \/ EnqueueVideoKeyframe
    \/ EnqueueVideoDelta
    \/ EnqueueAudio
    \/ FlushAudio
    \/ StartFileOffer
    \/ EnqueueBulkChunk
    \/ WriteOneMediaFrame
    \/ CompleteAndCommitFile
    \/ CancelOrTimeoutFile
    \/ \E req \in BOOLEAN : SetAudioRequested(req)
    \/ \E act \in ClientActivities : ChangeClientActivity(act)
    \/ ExpireForegroundLease
    \/ RaiseControlFrame
    \/ DeliverControlFrame
    \/ StallBulkWriter
    \/ ClearBulkWriterStall
    \/ TimeoutStalledQuicWriter

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(DeliverControlFrame)
    /\ WF_vars(TimeoutStalledQuicWriter)

MediaNonceMatchesWrites ==
    mediaNonce = mediaWrites

IndependentQueueBounds ==
    /\ audioQueue <= AudioMaxPackets
    /\ Len(bulkQueue) <= BulkMaxFrames

KeyframeNotEvictedByOtherLanes ==
    ~keyframeEvicted

BulkPrefixDelivery ==
    (filePhase = "receiving") =>
        \A i \in 1..Len(bulkQueue) : bulkQueue[i] = stagedChunks + i

CreditBound ==
    /\ sentChunks <= creditLimit
    /\ stagedChunks <= sentChunks
    /\ creditLimit <= FileTotalChunks

NoForbiddenWrite ==
    /\ (viewOnly \/ activeSession = 0) => ~stagingPresent
    /\ (filePhase = "receiving") => (fileOwnerSession = activeSession /\ ~viewOnly)

VerifiedExclusiveCommit ==
    /\ ~committedInvalidDigest
    /\ ~overwroteExisting

AudioSilentWhenBlocked ==
    (~audioRequested \/ clientActivity # "foreground" \/ ~foregroundLeaseAlive \/ activeSession = 0) =>
        (~hostAudioActive /\ ~clientAudioPlaying)

NoCrossSessionControlDelivery ==
    /\ ~deliveredStaleControl
    /\ (controlOwnerSession # 0) => (controlOwnerSession = activeSession)

ControlAvailableDuringBulkStall ==
    []((transport = "dualWSS" /\ controlOwnerSession # 0) => <>(controlOwnerSession = 0))

QuicBulkStallTimesOut ==
    []((transport = "quic" /\ mediaWriter = "bulkStalled") => <>(mediaWriter = "idle"))

=============================================================================
