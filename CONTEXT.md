# Vetro

Vetro is an open-source, end-to-end encrypted suite for remote macOS control from iPhone, iPad, and modern browsers across Local Network, Tailscale, Cloudflare Tunnel, and optional managed relays.

## Contexts

```domain
context Crypto shared : Sources/CryptoNoise/**
context Protocol shared : Sources/CoreProtocol/**
context Transport : Sources/TransportCore/**, Sources/RateControl/**, Sources/NetworkAdapters/**
context Host : Sources/CapturePipeline/**, Sources/InputEngine/**, Sources/AccessibilityReader/**, Sources/Commander/**, Sources/VirtualDisplaySPI/**, Sources/VirtualDisplayRuntime/**, apps/HostMac/**
context Client : apps/ClientApple/**, apps/ClientWeb/**
pure Sources/CryptoNoise/**
pure Sources/CoreProtocol/**
pure Sources/RateControl/**
pure Sources/TransportCore/**
```

## Language

**Host**:
The macOS application that captures display frames, enforces access policy, and injects authorized input.
_Avoid_: Server, daemon, agent
_Code_: `HostMac`

**Client**:
The iPhone, iPad, or browser application that renders streamed displays and sends touch, trackpad, keyboard, and dictation input.
_Avoid_: Viewer, mobile app
_Code_: `ClientApple`

**Pairing**:
The one-time cryptographic binding that exchanges static X25519 keys and a short-lived pre-shared key by QR code or manual details.
_Avoid_: Login, signup, registration
_Code_: `PairingPayload`

**Session**:
An authenticated, encrypted connection between one paired Client and one Host governed by a deterministic state machine.
_Avoid_: Link, stream session
_Code_: `SessionStateMachine`

**Transport Route**:
One ordered network path (`LAN`, `Tailscale`, `Cloudflare Tunnel`, or `Relay`) used during failover to reach a paired Host.
_Avoid_: Raw endpoint, socket route
_Code_: `TransportRoute`

**Way**:
The name that a person sees for a Transport Route. The Client and the Host take the order and the words from one type. In the apps, no way has the name LAN, Local Network or Cloudflare Tunnel. The row Cloudflare Tunnel in the Mac settings names the setup.
_Avoid_: Raw route name in UI text
_Code_: `MacWay`

| Order | Way | One line | It holds |
|---|---|---|---|
| 1 | Wi-Fi | At home, on the same Wi-Fi or cable network | `LAN`. The Mac or the phone can use a cable |
| 2 | Tailscale | From anywhere, with your own account | `Tailscale`, straight or through a relay |
| 3 | Cloudflare | From anywhere, on your own web address | `Cloudflare Tunnel`, and the Quick Tunnel for a short use |

A line about a live connection says "Connected on this network" for the first way, because the name Wi-Fi is not true for a cable.
iOS and macOS use the name Local Network for their permission, so a text about that permission says it one time.

**Dual-WSS**:
Two loopback WebSocket lanes (`/v1/ws/control` and `/v1/ws/media`) that isolate input and control traffic from video congestion on TCP tunnels.
_Avoid_: Single socket, HTTP tunnel stream
_Code_: `WebSocketLane`

**Tailnet Node**:
The Tailscale node that Vetro runs inside the Host or Client process, named `<device>-vetro`, so neither device needs the Tailscale app.
_Avoid_: Embedded VPN, built-in Tailscale, tsnet node

**Sharing**:
The state in which the Host listens, so that a paired Client can connect. One saved choice of the owner turns it on or off.
_Avoid_: Hosting in UI text, serving
_Code_: `HostSharingState`

**Remote Setup**:
The Host flow that signs in to a remote provider, shows one Pairing QR, and shows each Client that joins.
_Avoid_: Onboarding wizard, sign-up

**Predicted Cursor**:
A local pointer rendered on the Client ahead of decoded video frames so hand motion feels immediate.
_Avoid_: Remote cursor, echo cursor

**Mac Cursor**:
The pointer that macOS draws on the Mac screen. The Host can leave it out of the picture. It is not the text cursor, which the Mac app draws.
_Avoid_: Host cursor, system cursor
_Code_: `ControlMessage.setMacCursorShown`

**Sample Mac**:
A drawn Mac inside the Client that answers input with no Host and no Session.
_Avoid_: Demo Mode, sample Host
_Code_: `SampleMac`

**Vetro Display**:
A software display on the Host in the shape of the Client device, with a Mac text size that the person selects. The Client calls it Fit to iPhone or Fit to iPad, and the list of displays calls it Vetro Display.
_Avoid_: Dummy screen, fake monitor

**Only This Display**:
A Host function that makes each Mac screen a mirror of the Vetro Display, so that all windows are on the Client. Each end returns the old layout.
_Avoid_: Solo mode, screen off
_Code_: `OnlyThisDisplayDriver`

**Black Screens**:
A Host function that covers each Mac screen with a black window during a Session. The picture on the Client leaves the windows out, and the light of the screens stays on.
_Avoid_: Curtain, screen off
_Code_: `HostBlackScreens`

**Focus Window**:
A single macOS application window captured independently by the Host with window-local pointer coordinate mapping. The phone shows it after a tap on a window on the first screen, and in Windows when the Host cannot arrange that window.
_Avoid_: App stream, single-app mode
_Code_: `WindowIdentity`

**Window Arrangement**:
One window, two windows or Bring Here. The Host moves real Mac windows on the shown display and puts them back at the end of the Session.
_Avoid_: Tiling, window manager
_Code_: `WindowArrangement`

**Menu Command**:
One item in the menus of the front Mac app, named by the app and the full menu path. A person finds and runs it from the Client.
_Avoid_: Menu item in UI text
_Code_: `MenuCommandName`

**Device Group**:
A user-defined collection of paired Hosts (such as Home, Work, or Servers) organized in the Client workspace.
_Avoid_: Folder, workspace list

**Vetro Plan**:
The one paid offer of the App Store Client. It opens each function on each paired Host, and a person pays each year or once.
_Avoid_: Vetro Personal, Free plan, paid tier
_Code_: `PlanState`

**Entitlement Mode**:
The compile-time or StoreKit 2 policy deciding whether subscription checks run or stay unlocked for self-built binaries.
_Avoid_: License key, DRM, paywall flag
_Code_: `EntitlementMode`

**Session Hold**:
The Host power assertions that keep the Mac and its display awake while one authenticated Session is active. Each end of the Session releases them.
_Avoid_: Global wake lock, sleep timer toggle
_Code_: `HostSessionHold`

**Awake Hold**:
The choice of the owner that keeps the Mac awake between Sessions while it has power. It needs Sharing and a paired Client.
_Avoid_: Caffeinate, no-sleep mode
_Code_: `HostAwakeHold`

**Care Preview**:
The Session-scoped cleanup or app-removal snapshot issued by the Host before confirmation. Only the newest preview can be confirmed, and only its listed items can be removed.
_Avoid_: Instant cleanup, silent uninstall, blind delete
_Code_: `CarePreview`

**Cleanup Group**:
One kind of junk on the Mac with its places, its loss for the person and its end: deleted or in the Trash. Only a group that apps make again is on at the start.
_Avoid_: Junk category, cleaning module
_Code_: `CleanupGroupKind`

**Approval**:
The answer of a person on a paired Client that lets the Host do one exact thing one time. It needs Face ID or Touch ID one time for each visit, or each time with the Strict level. The choice Never in Customize asks for none.
_Avoid_: Consent, permission, confirmation
_Code_: `ApprovalLedger`

**Agent Request**:
The question of a coding agent on the Mac for the permission to run one command. An Approval on a paired Client allows it one time.
_Avoid_: Agent approval, tool call
_Code_: `AgentCommand`

**Ask Step**:
The one next step that the Host found on the screen for the words of a person. An Approval on the phone lets the Host do it one time.
_Avoid_: Task, automation, AI action
_Code_: `AskStep`

**Conversation**:
The last requests that a person made to Ask on the Mac, with the app, the control and the field that they were about. The Host keeps it in memory for some minutes.
_Avoid_: Chat log, context window
_Code_: `Conversation`

**Capability**:
One named kind of step on the Mac, such as `menu.run` or `text.append`. A person sees it in plain words before a Skill can use it.
_Avoid_: Function call
_Code_: `Capability`

**Skill**:
A list of phrases and named steps for one or more Mac apps, with no code. It works only in its apps and with its permissions. Its steps follow the approval setting of the Mac.
_Avoid_: Automation script, macro
_Code_: `Skill`

**Command Model**:
The optional model on the Mac that selects steps for the words of a person from a list that the Host makes. It is separate from speech recognition.
_Avoid_: Agent brain, assistant model
_Code_: `ModelCommander`

**Lent Microphone**:
A paired Client whose open page turns speech into text for Ask on the Mac. Only the text leaves the Client.
_Avoid_: Remote microphone, audio source
_Code_: `LentMicrophone`

**Word Line**:
The encrypted connection of a Lent Microphone. It carries only words and a short state, and it is not a Session.
_Avoid_: Microphone session, audio channel
_Code_: `WordLineLink`
