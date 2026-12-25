---- MODULE WebsiteFirstPage ----
EXTENDS Naturals

Newest == 3
Choices == {"none", "play", "pause"}
Views == {"none", "part", "most"}

VARIABLES
    released,
    feedWorks,
    shownRelease,
    refreshed,
    draftLinksSelfBuild,
    liveLinksSelfBuild,
    view,
    wantsLessMotion,
    choice,
    isPlaying,
    isLoaded,
    wasAllowed

siteVars == <<released, feedWorks, shownRelease, refreshed, draftLinksSelfBuild, liveLinksSelfBuild>>
clipVars == <<view, wantsLessMotion, choice, isPlaying, isLoaded, wasAllowed>>
vars == <<siteVars, clipVars>>

Allowed(inView, lessMotion, chosen) ==
    \/ /\ chosen = "play"
       /\ inView \in {"part", "most"}
    \/ /\ chosen = "none"
       /\ inView = "most"
       /\ ~lessMotion

Plays(inView, lessMotion, chosen) ==
    /\ chosen # "pause"
    /\ inView # "none"
    /\ chosen = "play" \/ inView = "most"
    /\ chosen = "play" \/ ~lessMotion

TypeOK ==
    /\ released \in 1..Newest
    /\ feedWorks \in BOOLEAN
    /\ shownRelease \in 0..Newest
    /\ refreshed \in BOOLEAN
    /\ draftLinksSelfBuild \in BOOLEAN
    /\ liveLinksSelfBuild \in BOOLEAN
    /\ view \in Views
    /\ wantsLessMotion \in BOOLEAN
    /\ choice \in Choices
    /\ isPlaying \in BOOLEAN
    /\ isLoaded \in BOOLEAN
    /\ wasAllowed \in BOOLEAN

Init ==
    /\ released = 1
    /\ feedWorks = TRUE
    /\ shownRelease = 1
    /\ refreshed = TRUE
    /\ draftLinksSelfBuild = FALSE
    /\ liveLinksSelfBuild = FALSE
    /\ view = "none"
    /\ wantsLessMotion \in BOOLEAN
    /\ choice = "none"
    /\ isPlaying = FALSE
    /\ isLoaded = FALSE
    /\ wasAllowed = FALSE

ReleaseVersion ==
    /\ released < Newest
    /\ released' = released + 1
    /\ refreshed' = FALSE
    /\ UNCHANGED <<feedWorks, shownRelease, draftLinksSelfBuild, liveLinksSelfBuild, clipVars>>

ChangeFeed ==
    /\ feedWorks' = ~feedWorks
    /\ refreshed' = FALSE
    /\ UNCHANGED <<released, shownRelease, draftLinksSelfBuild, liveLinksSelfBuild, clipVars>>

RefreshPage ==
    /\ shownRelease' = IF feedWorks THEN released ELSE shownRelease
    /\ refreshed' = feedWorks
    /\ UNCHANGED <<released, feedWorks, draftLinksSelfBuild, liveLinksSelfBuild, clipVars>>

EditPage ==
    /\ draftLinksSelfBuild' = ~draftLinksSelfBuild
    /\ UNCHANGED <<released, feedWorks, shownRelease, refreshed, liveLinksSelfBuild, clipVars>>

PublishSite ==
    /\ feedWorks
    /\ ~draftLinksSelfBuild
    /\ liveLinksSelfBuild' = draftLinksSelfBuild
    /\ shownRelease' = released
    /\ refreshed' = TRUE
    /\ UNCHANGED <<released, feedWorks, draftLinksSelfBuild, clipVars>>

FollowClip ==
    /\ isPlaying' = Plays(view', wantsLessMotion', choice')
    /\ isLoaded' = (isLoaded \/ isPlaying')
    /\ wasAllowed' = (wasAllowed \/ Allowed(view', wantsLessMotion', choice'))
    /\ UNCHANGED siteVars

ScrollPage ==
    /\ view' \in Views
    /\ UNCHANGED <<wantsLessMotion, choice>>
    /\ FollowClip

ChangeMotion ==
    /\ wantsLessMotion' = ~wantsLessMotion
    /\ UNCHANGED <<view, choice>>
    /\ FollowClip

PressButton ==
    /\ view # "none"
    /\ choice' = IF isPlaying THEN "pause" ELSE "play"
    /\ UNCHANGED <<view, wantsLessMotion>>
    /\ FollowClip

Next ==
    \/ ReleaseVersion
    \/ ChangeFeed
    \/ RefreshPage
    \/ EditPage
    \/ PublishSite
    \/ ScrollPage
    \/ ChangeMotion
    \/ PressButton

Spec == Init /\ [][Next]_vars

ShowsAPublicRelease == shownRelease \in 1..released

ShowsTheNewestAfterARefresh == refreshed => shownRelease = released

LinksNoSelfBuild == ~liveLinksSelfBuild

MovesOnlyWhenAllowed == isPlaying => Allowed(view, wantsLessMotion, choice)

TheButtonAlwaysWorks == choice = "play" /\ view # "none" => isPlaying

LoadsNoFilmBeforeItIsAllowed == isLoaded => wasAllowed

====
