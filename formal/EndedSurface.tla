---------------------------- MODULE EndedSurface ----------------------------
EXTENDS Integers, Sequences

CONSTANTS MaxSurface, QueueSpace

VARIABLES surface, toEnd, limit, hands, queue, writing, last

vars == <<surface, toEnd, limit, hands, queue, writing, last>>

Surfaces == 1..MaxSurface

TypeOK ==
    /\ surface \in Surfaces
    /\ toEnd \in 0..MaxSurface
    /\ limit \in 0..MaxSurface
    /\ hands \subseteq Surfaces
    /\ Len(queue) <= QueueSpace
    /\ \A i \in 1..Len(queue) : queue[i] \in Surfaces
    /\ writing \in 0..MaxSurface
    /\ last \in 0..MaxSurface

Init ==
    /\ surface = 1
    /\ toEnd = 0
    /\ limit = 0
    /\ hands = {}
    /\ queue = <<>>
    /\ writing = 0
    /\ last = 0

TakePicture ==
    /\ toEnd = 0
    /\ surface \notin hands
    /\ hands' = hands \cup {surface}
    /\ UNCHANGED <<surface, toEnd, limit, queue, writing, last>>

RefusePicture ==
    /\ \E s \in hands :
        /\ s <= limit
        /\ hands' = hands \ {s}
    /\ UNCHANGED <<surface, toEnd, limit, queue, writing, last>>

QueuePicture ==
    /\ Len(queue) < QueueSpace
    /\ \E s \in hands :
        /\ s > limit
        /\ hands' = hands \ {s}
        /\ queue' = Append(queue, s)
    /\ UNCHANGED <<surface, toEnd, limit, writing, last>>

StartWrite ==
    /\ writing = 0
    /\ queue # <<>>
    /\ writing' = Head(queue)
    /\ queue' = Tail(queue)
    /\ UNCHANGED <<surface, toEnd, limit, hands, last>>

EndWrite ==
    /\ writing # 0
    /\ last' = writing
    /\ writing' = 0
    /\ UNCHANGED <<surface, toEnd, limit, hands, queue>>

NextSurface ==
    /\ surface < MaxSurface
    /\ toEnd = 0
    /\ surface' = surface + 1
    /\ toEnd' = surface
    /\ UNCHANGED <<limit, hands, queue, writing, last>>

EndSurface ==
    /\ toEnd # 0
    /\ limit' = toEnd
    /\ queue' = SelectSeq(queue, LAMBDA s : s > toEnd)
    /\ toEnd' = 0
    /\ UNCHANGED <<surface, hands, writing, last>>

Next ==
    \/ TakePicture
    \/ RefusePicture
    \/ QueuePicture
    \/ StartWrite
    \/ EndWrite
    \/ NextSurface
    \/ EndSurface

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(TakePicture)
    /\ WF_vars(RefusePicture)
    /\ SF_vars(QueuePicture)
    /\ WF_vars(StartWrite)
    /\ WF_vars(EndWrite)
    /\ WF_vars(EndSurface)

NoEndedPictureWaits == \A i \in 1..Len(queue) : queue[i] > limit

NoOldPictureAfterANewOne == writing # 0 => writing >= last

TheCurrentSurfaceIsOpen == limit < surface

TheNextPictureArrives == \A s \in Surfaces : surface = s ~> last = s \/ surface > s

=============================================================================
