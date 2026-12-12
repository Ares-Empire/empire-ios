# Arestia app — decision record

**Decided 2026-11-19 (owner).** Since build 2 (2026-11-20): renaming devices in flatd, the Lighting section, no
Automations card ("After build 2" below). Status (2026-11-20): built and tested on the simulator against a fake flatd
(`scripts/fake-flatd.py`, HTTPS with its own identity and pairing code); one flat per install (below), which replaced
the re-pairing in place after the fifth review; merged after the final review (round 9, SAFE); not yet run against the
real flatd. The name: Arestia (Ares + Hestia,
goddess of the hearth and home), confirmed by the owner on 2026-11-19.

Arestia is the flat on the iPhone: the fans, the blinds (Rollos), the modes and scenes and the flat in 3D, all through
the owner's own flat service **flatd** on the home network or through its enrolled remote listener. The app talks
to flatd for all commands. The Bluetooth presence board only relays signed challenges and responses. Flatd is the
one place for drivers, modes, timers and history, and Claude, the desktop viewer, NFC tags and the app all use it.
flatd's contract and the flat itself are private (they are not in any Ares Empire repo); this repo holds no flat data:
devices, their names, rooms, modes and scenes come from flatd at runtime, and the 3D page is flatd's `GET /viewer`,
loaded with the key and never bundled.

## What the owner asked for (2026-11-19, his words)

- "Now I want proper phone control. I say we start with our own app so it can be better than apple home."
- "yes ares app. name? no account needed, just me."
- "An overview of functions and automations (connected things). the flat model but well made for easy navigation on an
  iphone. so not many buttons and big menu but just easy navigation and movement. needs good design. phone model actions
  should affect things too (like activating a fan). fans with timers is good. blind controls also good. live state yes,
  also displayed in model. modes yes also. shortcuts good idea, especially control center (widgets not needed yet)."
- "i wanna set up a process and NFC tag which upon tapping rolls the blinds up and activates both fans. default
  indefinetly. but in the app it shows that cooking is active and one click deactivates fans and rolls blind to fav
  spot." (He also named the one blind cooking moves; that stays in flatd's private config.)

## The decisions

- **No Ares account** (owner: "no account needed, just me"), like Aresium. Arestia authenticates to flatd with flatd's own key, entered once. So:
  no login screen, not in the shared login's Keychain group or App Group, no account section in Settings
  (Settings receives only the app identity). Arestia is outside `EmpireAppIdentity.all` (the
  account server has no `arestia` service). Contact & support goes without a login, as Aresium's does. Arestia uses the shared design,
  including English and German, light and dark, Settings behind the gear and the band at the end of the main screen.
- **Pairing once, and who the app trusts** (2026-11-19, flatd contract v1.2; replaces "the key goes only to an address
  that answers like flatd"). On the home network flatd speaks **HTTPS only**, with a self-signed certificate for one
  private key it made itself. `flatd pair`, run on flatd's own machine, shows a QR code with JSON
  `{"url", "token", "spki_sha256"}`: where flatd is right now, its key (the bearer token), and its **identity**, the
  SHA-256 of its public key. The owner scans it with Arestia's own scanner (or pastes the same text); that is all there is
  to enter. From then on the app talks only to a server that proves in the TLS handshake that it holds that key
  (`FlatdPin`, checked by `FlatdTransport`'s session delegate on every connection). Before that proof nothing is
  sent: no key, no request. So:
  - a device that poses as flatd (a forged Bonjour answer, ARP, the saved address on another Wi-Fi) gets nothing, and
    someone listening on the Wi-Fi reads nothing;
  - **Bonjour and the saved address are only where to look.** The app tries the saved address, then every address
    `_flatd._tcp` is advertised at, and keeps the one where the pinned key answered. No Bonjour name is remembered;
  - the pin is the **key, not the certificate**, and nothing else about the certificate is checked (no CA, no name, no
    dates). So flatd can renew its certificate, get a new address or machine name, or move to the always-on box with
    its identity folder, without pairing again. A new key or a new token on flatd's side means pairing again
    (a new token: Settings → Pair again, the same flat; a new key is another identity, so another flat: Forget first);
  - nothing in the app speaks plain HTTP: no App Transport Security exception, the transport and the event stream
    refuse a non-TLS address themselves, a pairing code with a plain address is refused, and a saved pairing without a
    pin (from a build before this) counts as no pairing;
  - no redirect is ever followed, no proxy set up on the iPhone is used, and iOS fetches nothing on the certificate's
    behalf; one URLSession per pin, so a connection checked against one identity never carries a request for another;
  - never an `arestia://` link with the key (another app may claim the scheme and would get it when the camera opens
    the link), and no pairing by key alone or by address: neither carries the identity.

  **Why this and not the alternatives.** An HMAC challenge in `/api/health` (flatd proves it knows the key before the
  app sends it) would stop a device that merely answers at the address, but the key would still cross the Wi-Fi in
  the clear on every request, and someone relaying between the phone and the real flatd passes the challenge and
  reads it. Three review rounds had each found the same root one level deeper (the app cannot prove who answers on
  plain HTTP); only an authenticated, encrypted channel removes it. Pinning the certificate itself (its fingerprint)
  would work until the certificate is renewed and then force a new pairing; pinning the key does not. A CA or an
  account would be more machinery for one phone and one service.

  The pairing (address, key, pin; one item) lives in Arestia's own Keychain group, shared with its Control Center
  extension and readable after the first unlock, so a control works from the lock screen (never synced, never
  restored to another device). Settings → Flat service shows the address flatd was last reached at and the identity's
  first 16 hex digits, the same ones `flatd pair` prints under its QR code and flatd logs at startup.
- **One flat per install** (the lead's decision, 2026-11-20, after the fifth review). The app is paired with one flatd
  identity at a time, and another flat is paired only after **Settings → Forget this flat**.
  - *Why.* The trust boundary held in four reviews in a row (the key and every command reach only a server that proved
    the pinned key). But five reviews in a row found a new variant of one other class: consistency when the phone is
    re-paired from one flatd to a *different* one in the middle of use (the old 3D page, its queued task, saved Shortcut
    and control choices, a second window's counter, the picker's two readings, the connect task's late reading of the
    code, then the Control Center toggles' value and action and `FlatdReach`'s results). The owner has one flat and one
    flatd. Chasing multi-flat consistency through every surface costs more than it is worth, so the case is removed by
    design instead of patched one level deeper again.
  - *What Forget does* (`FlatSession.forget`): the pairing and everything kept for it go (the Keychain item; in the App
    Group the devices' names and a mode's trouble note, `FlatdConnection.forget`); the store retires
    (`FlatStore.retire`: its loop and every command cancelled, its event stream ended, its listeners and so the 3D
    page's bridge dropped, its state cleared, and whatever of it is still on its way finds it retired and changes
    nothing); a new store without a pairing takes its place, and the app's screens are built anew with it (the old web
    view and its bridge are dismantled with them); the controls read again. If the Keychain keeps the item, nothing
    changes and the app says so. A choice made in a Shortcut or a control carries the pairing it was made in
    (`SavedDevice`; iOS keeps those parameters and the app cannot delete them), so after Forget it acts on nothing.
  - *A store lives for one pairing.* `FlatStore.pairingID` is fixed for its life; a store never switches flat. A first
    pairing also makes a new store (the one without a pairing retires). A store that finds another pairing saved, or
    none (only Forget or a Debug launch argument can do that), retires and the session builds the right one.
  - *Codes.* A first pairing connects as soon as a well-formed code is scanned (and replaces an item that is no
    pairing, from a build before flatd had an identity). A fresh code of the same flat (the same pin) renews key and
    address in place, written only over the version read (the Keychain item's label is a revision, so a late address
    update from a control never brings back an older key); the stream starts again with the new key and the 3D page
    loads again. A code of another flat while one is paired is refused at once, before anything is asked anywhere:
    "This is a different flat. Forget the current one first." There is no switch in place, and no confirmation step.
  - *Controls, Shortcuts and Siri act on the flat paired when they run*: a Control Center toggle is "my flat's
    cooking", not one flat's. After Forget and a new pairing they act on the new flat by definition. A device chosen
    in one (a blind, a fan) that the flat does not have (flatd answers 404 for it, or it was chosen before Forget)
    fails cleanly ("This blind isn't in your flat anymore. Choose it again.") and nothing else moves (iOS asks the
    app for a saved choice, and one the flat does not have comes back as "Not in your flat" rather than none, which for
    the fans' optional choice would mean every fan; round 8); the Blind control
    then shows "Not in your flat" under the plain word Blind, never its old name or a made-up state. A blind flatd
    has no position for (offline, or before the board's first reading) shows "Position unknown", never Up.
  - *Nothing starts after Forget, in any process* (round 6): every request with a pairing's key starts only while
    that pairing is the saved one, checked under one lock that Forget's delete takes too (`FlatdDispatchLock`, a file
    in the App Group locked with `flock`, so the app and the Control Center extension share it). The pinned transport
    makes and resumes the request's task inside that same step (`FlatdTransport`, `FlatdGate`), so no await and no
    other process can come between the last check and the start: a request either started before Forget, or never.
    The lock is held only for that moment, never across a wait (iOS ends a process suspended with a lock in the App
    Group), and it fails closed (round 7): without its file (in Application Support, never in Caches, which iOS may
    empty) no request with the key starts and Forget reports that it failed. The event stream and a fresh code of the
    same flat start inside the gate too; only a first pairing asks flatd before anything is saved. A Shortcut's answer
    (or flatd's refusal) counts only while its pairing is still the saved one; one that arrives after Forget is dropped,
    one the Keychain cannot vouch for says so. A root built anew (a language switch) retires its session's store, so no
    old store's work goes on beside the new one.
  - *Accepted.* Until Control Center reads a control again after Forget, its toggle may show the old flat's state.
    Losing flatd's identity key (a new machine without its identity folder) makes it another flat: Forget and pair
    anew.
  - *Accepted risk: a request already on the wire* (the lead, 2026-11-20, after the seventh review). "Started before
    Forget" means the request's task was resumed before the delete. Its connection and TLS handshake may still be under
    way when Forget completes, so its first bytes can leave a few milliseconds after it, to the forgotten flat, which
    still has to prove its pinned key first. That counts as already on the wire: the command was given by the owner,
    before Forget, to his own flat. There is no cross-process registry of requests in flight that Forget waits for and
    drains; nothing new starts after Forget.
  - *Out of scope by design*: consistency between two flats without Forget in between, since the app never does that.
- **The Keychain may fail to answer** (before the iPhone's first unlock after a restart, or a hiccup): that is never
  taken as "no pairing" (`FlatdConnection.Saved.unreadable`). The live loop and the session read again with growing
  pauses; a command says "Arestia couldn't read its pairing just now", and the 3D tab shows it with Try again.
- **One window** (`UIApplicationSupportsMultipleScenes` false, the generated scene manifest off): one session, one
  store at a time. The 3D page speaks only once WebKit committed the very navigation the app started for it
  (`PageHandover`).
- **What the pin does not cover:** anything behind flatd (how flatd reaches its devices is flatd's own matter, in
  its private contract); what the 3D page does inside WebKit beyond HTTP and WebSocket loads, which are blocked (the
  page is flatd's own, fetched from the proven flatd, and is trusted as that); and someone who can read flatd's
  machine (its `key.pem` and config) or this iPhone's Keychain, or who photographs the QR code while it is on screen:
  they have what flatd or the phone has.
- **Two tabs and the gear** ("not many buttons and big menu"). **Home** shows the status, the alarm card when flatd
  has an alarm (B423d), the top row, the Cooking card while Cooking is active, then Fans, Lighting, Blinds, Climate,
  Doors and More.
  Fans have on/off, timers and time left. Blinds show their position and support dragging, up, favourite, down and
  stop. Climate opens the sensor places and holds the radiator thermostat. More holds plugs and other devices.
  **Flat** is the full-bleed 3D model. Settings holds the flat service's state and identity, Pair again, Forget this
  flat, and the shared settings.
- **Home tiles (B421b).** When there are temperature sensors, the first tile shows the mean of the online fixed sensors,
  or "–" when none reports, with `Degrees` as on the Climate card, titled Temperature (Temp. only where the whole word
  doesn't fit on one line, as in the four-tile row of a flatd without tiles). Tap it to scroll to the first
  thermostat, or to the Climate card when there is no thermostat. Reduce Motion skips the animation. Inactive modes
  and scenes with a tile position follow in tile order. Tiles stack vertically at larger text sizes. Cooking's tile
  hides while its card is active. When all modes and scenes omit the tile field, Home shows every inactive mode and
  every scene as before. With the tile field present, Home shows only the configured tiles. The fake flatd offers Cooking and Lamp tiles and also defines two
  untiled scenes, Air out and All down. Use `--no-tiles` to see the older behavior.
- **Live state** from flatd's event stream (`wss://…/api/events`, the key in its header): the snapshot, then every change whoever made it (the
  app, Claude, a wall switch, a timer). It reconnects by itself with growing pauses and pings every 20 s, so a sleeping
  Mac is noticed. Not reachable: the last state stays, marked "Last seen 18:40", and one calm card when there is no
  state at all ("The Mac may be asleep, or you're not at home"); no alerts. Back from the background, or when the
  stream drops, the last state shows as "Reconnecting…" until flatd's next snapshot, never as "Live". Nothing is shown
  as done before flatd confirmed it: a blind follows the finger while it drags, and once let go reads "Sending: 40 %
  closed" until flatd answered that very request or its state confirmed that target (an older drag's answer never
  clears a newer one; a failure puts flatd's position back, with the reason). The commands for one device (or one
  mode) go to flatd one after another in the order given, from Home and the 3D page alike (round 8: two taps on a fan
  in 3D could otherwise arrive the other way round); a blind's command still waiting when a newer one comes is not
  sent (also when the newer one comes while flatd is still being found), so Stop never arrives before the movement it
  stops, and positions dragged past while one is out are not sent at all.
- **Cooking** is flatd's mode `cooking` (which devices it moves and how is flatd's own config: on, the fans and one
  blind up; off, the fans off and that blind to its favourite spot). The app shows it while active with since when and
  what its devices do right now, and Done cooking ends it, with Undo for a few seconds. A device that did not follow is named
  ("Didn't answer: …"); the mode stays as flatd recorded it. Changed outside the app (the Cooking control, a Shortcut,
  the NFC tag), the devices that did not follow are kept with the mode's state (`ModeTrouble`, in the App Group, for two
  hours at most, while the mode is still in that state, written and cleared only for the pairing it belongs to, and
  cleared by a change where every device followed: a start, which sends every device its command again, or an end of
  a mode that was on; a second End cooking, which sends no device commands, leaves it): the
  control reads "On · not all followed" for as long; the app says which ones, once (its own acknowledgement, which
  leaves the control's line alone), at once while it follows flatd (a Darwin notification, and again when flatd's mode
  event arrives after it) or with its next snapshot. A device that does not confirm in time (504) may still have
  switched: the app says it did not confirm, never that nothing changed.
  flatd itself keeps no record of them. Siri and Shortcuts say only what flatd's answer confirmed ("Cooking is on.",
  "Cooking is off.", a scene's "Not everything followed." with the names, a blind's state as flatd answered it), never
  what the devices are assumed to do; nothing is read before a command to word it.
- **The 3D tab** shows flatd's phone viewer in a web view and speaks its bridge (the viewer's `BRIDGE.md` v1: the
  handler `flat3d`, `flat3d.receive`, one result per request): taps in 3D go to flatd through the app, live state goes
  back to the page. The app fetches `GET /viewer` itself, over the pinned connection, and hands the page to the web
  view (under a made-up `.invalid` origin, with every network load blocked): the web view never talks to the network,
  the key never enters it, and flatd's identity is checked in one place instead of also in WebKit.
  The page's panel offers Live, Day and Evening light, desk, cooking ventilation and square lamp controls
  (owner, 2026-12-03). The app keeps the viewer's opaque `prefs` object (up to 4 KB serialized) and returns it
  in every `config` (`{}` if there is no saved object). The former Always daylight switch in Settings migrates an
  enabled choice to `{"light":"day"}` if the viewer has saved nothing yet. While the visible page reports Evening,
  the status bar uses light text over the dark view.
- **The 3D page is kept on the phone** (2026-11-20, the owner: "the flat model takes a while to load, can we improve
  that?", "keeping it loaded when switching tabs is smart", and "copy on phone seems sensible too"). The app keeps
  one copy in its own container under `Application Support/ArestiaViewer/`, excluded from backups and readable
  after the first unlock (`completeUntilFirstUserAuthentication`). The copy must match the pairing's id and
  flatd's pinned key and pass its SHA-256 check. Forget deletes it. The app shows the copy as soon as it can and
  checks its ETag with flatd in the background. A 304 or identical bytes leave the document in place, a failed
  check leaves the copy visible, and changed bytes replace the document at once. The web view keeps the document
  across tab switches and uses a nonpersistent data store. If WebKit ends the page process, the app reloads
  from the copy when the app is active and the tab is visible. The page reports how long its load took (BRIDGE.md `log` with `timing`), and
  the app logs it with its own steps (copy read or download, handed over, committed, ready; category `viewer`,
  numbers only, public), so real-phone numbers can be read from a sysdiagnose. Walking through the flat (2026-11-20)
  is the page's own; the app only hears `view` with `walk`.
  Codex's review (NOT SAFE, four findings) and the fixes: walking, a tap's nearby search (30 px) takes only a device
  in sight, so a tap on a wall walks and never switches the lamp or fan behind it (the viewer, `phone/index.js`
  `inSight`) (1); the renaming merged in, so the snapshot carries `default_label` and `device` events reach the page
  (2); a copy that ended WebKit early twice in a row is not shown again while it stays the same bytes, and the next
  load, an automatic one or Try again, fetches flatd's page whole (`EarlyEnds`) (3); whenever the Keychain says for
  certain that no pairing is saved (every launch without one), the kept page's removal runs again, so one Forget
  could not finish (the app ended first) leaves nothing behind (4). Tests: `ViewerNamesTests`, `CrashingCopyTests`,
  `ForgottenPageCleanupTests`, the viewer's `npm run phone`.
- **Shortcuts, Siri and NFC** (App Intents, `ArestiaShared/ArestiaIntents.swift`): Start cooking, End cooking, Fans on
  (minutes and fan optional), Fans off, Move a blind (which, and up / down / favourite / stop, from flatd's list), Air
  out, All blinds down. The owner's NFC tag is a personal automation in Shortcuts that runs Start cooking. They run without
  opening the app.
- **Control Center** (`ArestiaControls`, iOS 18 `ControlWidget`): Cooking and Fans as toggles, and a Blind control per
  blind (chosen when it is added; up when on, down when off). Home-screen widgets: not yet (owner).
- **Look:** the province apps' wall and glass cards, with **hearth ember** as the one accent (`AppAccent.arestia`:
  `#FF9A62` dark, `#A8481A` light, 4.98:1 on the light wall), used only for what is on or the one thing to press. The
  mark is real fire (owner, 2026-11-20: "lets go real fire", after five rounds of drawn flames and Hestia busts,
  which he found ugly or too close to Artemis): the icon a flame on black, the header's mark the same flame on clear,
  with a light-appearance variant whose core is gold instead of white and whose fringe is orange instead of pink, so it
  reads on the light wall. Generic fire, nothing of the flat.

## Using the app away from home (B359)

Home, the 3D tab and the app's commands use the saved home and remote listeners through the pinned route choice
in [Arestia's as-built notes](apps/Arestia.md#app-route-switching-b359-p7b). A Wi-Fi change triggers a new choice.
The app checks for home every minute while using the remote stream on Wi-Fi. If a healthy stream drops and the next
choice cannot reach the service, Home and Settings show **Not reachable** immediately. Home keeps the last state
marked with that status. A new stream begins with a full snapshot.

The 3D tab opens its saved copy first and checks for changes in the background. A first visit away can load the
page through the remote listener when the phone is unlocked and remote access is enrolled. **Settings → Flat
service → Away from home** shows **Ready** when the remote listener is enrolled. **Not set up** asks the user to
connect once at home. **Current route** reports the route of the live stream. **Home identity** shows the pin from
the home pairing code. The remote listener uses its own enrolled key.

## After build 2 (2026-11-20, the owner's first day with it)

The owner, after trying build 2 on his iPhone: he loved it, and asked for three changes.

- **Renaming devices.** "can we make the names of things changable so I can name rename things?"
  - *Where the name lives: in flatd*, not in the app (flatd contract v1.3, `PATCH /api/devices/{id}` with
    `{"label": …}`; flatd 1.3 keeps the own name in its database over the config's). So the app, its Shortcuts and
    Control Center controls, the 3D page, the desktop viewer and Claude all read one name. A name kept in the app
    would have been a second truth that Shortcuts, the controls and Claude never see.
  - *The rules are flatd's*: trimmed, 1 to 40 characters, no control characters or line breaks; an empty name (or
    the config's own) brings the config's name back. Every device reports that config name as `default_label`.
    The field applies the same rules while typing (`DeviceNames`), so flatd refuses nothing the field let through.
  - *Every client hears it*: flatd sends `{"type": "device", "device": Device, "source": …}` and the next snapshot
    carries the name. The app takes the name from it (`FlatStore.apply`, `Device.named(like:)`; the state stays the
    state events'), keeps it for Shortcuts' choices (`FlatdConnection.remember`), asks Control Center to read again
    when a blind's name changed (its control shows the name), and passes the event on to the 3D page as flatd sent
    it, `source` included (BRIDGE.md: a page ignores what it does not know).
  - *One file for the names* kept for Shortcuts and the controls (`DeviceNameFile`, `device-names.json` in the App
    Group's `Library/Application Support/Arestia`, beside the lock file): the pairing they belong to, a version (new
    with every write) and each device's id, kind and name. It is the one source of truth for the app and the Control
    Center extension. Every change is one read and one write under the lock both processes share (`flock`, the one
    Forget takes), and the write replaces the whole file in one step, so a writer always decides on what the other
    process last wrote. Build 2 kept the names in the App Group's `UserDefaults`; a value set there reaches the
    other process some time later, so the extension could take the lock, still read the names from before the app's
    write and put an older list over them. That path is gone (nothing reads the old key; the next snapshot or Forget
    removes it). Names come in three ways, each with its rule (`FlatdConnection`):
    - a **snapshot** of the app's stream is flatd's whole list, in the stream's order: it replaces the list;
    - **one device's name, confirmed** (a `device` event, a rename's answer) is laid over that device alone
      (`rememberName`). The app's list of the other devices can be older than what a picker read while the stream
      was down, so it is never written along;
    - **a list a request read** (`GET /api/devices`: a picker, a control, a pairing code's check) replaces the list
      only if nothing was kept since that request began (the version read before it), so an older list never brings
      back a name from before a rename.
    What is shown is always the latest name accepted for the paired flat, read from the file after the request's
    list was offered to it: Shortcuts' choices, the names in an intent's answer, and the Blind control, which shows
    its own request's position under the name kept (`FlatActions.read`), never the name of a list the file refused.
    The gallery preview shows the chosen blind's name as kept for the paired flat now, else "Blind" (never the name
    stored in the control's configuration, which may be a forgotten flat's). Forget removes the file, and names are
    read only while their pairing is the saved one.
  - *The look* (Claude): a long press on a device's row (on a blind: on its words and buttons, not on the window,
    which a slow drag would otherwise turn into a long press) offers **Rename** and, once renamed, **Original name**
    with flatd's name under it. Rename turns the name into a field where it stands, as Arestemis's and Aresium's names
    do: the name's own font, in a well reaching into the margin, the name selected, the clear button, **Cancel**
    beside it; Return or scrolling away saves what was edited. A field left as it opened sends nothing, so a rename
    made elsewhere meanwhile stands and a config name longer than 40 characters is never cut. An empty field shows
    flatd's name in grey. No autocorrection (names are names). The new name shows in muted ink until flatd confirmed
    it, never as done before; Rename (and Original name, and VoiceOver's action) wait until flatd answered the
    request, even when the stream confirmed the name first, so a second name is never dropped unseen.
  - *An older flatd* (before v1.3) answers 405: the line at the bottom says "This flat service can't rename yet.
    Update flatd, then try again." and the name stays.
- **No Automations card.** "why are there these text boxes for automations at the bottom? I dont think we need
  them." The card at the end of Home is gone (`AutomationsCard`, `Model/Automations.swift`, its strings, its test and
  `-scrollTo automations`). The modes and scenes stay as the three tiles at the top. His earlier wish for "an overview
  of functions and automations" is met by those tiles and the sections; the card only explained, in sentences, what
  the tiles, the NFC tag and Control Center do. He asked for it, so it needs no further sign-off.
- **Lighting.** "put the lamp under 'Lighting' in Arestia" (relayed by the lead, 2026-11-20). Lights (`kind` light)
  get their own section, **Lighting** / **Licht**, after Fans and before Blinds: a card with each light's name, its
  state and on/off, renamed the same way. Plugs and kinds a newer flatd brings stay under More.

Codex's review of the renaming (gpt-6.2-astra, 2026-11-20, NOT SAFE, eight findings) and its fixes, all with tests:
an untouched field saved the name it opened with (finding 1); a confirming event re-enabled Rename while the request
was still out (2); an older device list could overwrite a rename in the names kept for Shortcuts and the controls (3);
in flatd 1.3, a rename cancelled during its database write never reached memory or the clients (4); the Blind
control's preview named a forgotten flat's blind (5); a long paste was cut in quadratic time on the main thread (6);
flatd compared a name in NFC with the config's raw spelling (7); the `source` of a `device` event was dropped on its
way to the 3D page (8).

Round 2 (NOT SAFE, five findings), answered by changing the two designs at their root rather than by one more guard:
- flatd 1.3.1: the store owns each device's state and drivers read it there; a driver's own copy could fall behind
  after a cancelled write and then report older values (1). Recorded in flatd's API.md.
- The names kept for Shortcuts and the controls are one file, as above: no `UserDefaults` between the two processes
  (2), a confirmed rename laid over its device alone (3), the Blind control showing the name kept (4).
- The fake flatd restores a config name compared in NFC, as flatd does (5).
Tests: `NameFileTests` (two connections that share only the files, as the app and the extension do; a real second
process holding the lock and replacing the file, started from the test on the simulator), flatd's `test_rename.py`.

Round 3 (NOT SAFE, six findings), each fixed where it arises:
- flatd 1.3.2: a mode's row and its history entry are one transaction that a failure undoes as a whole; a refused
  history entry had left the row in the open transaction, and a later rename committed a Cooking that never ran (1).
- A reading of flatd's list is reconciled with the names kept inside `FlatdReach.run` (`FlatdConnection.named`), so
  the run's last check of the pairing covers it: the Blind control could show a forgotten flat's blind when Forget came
  between that check and the names (2). A pairing retired meanwhile gives nothing; only where no names can be kept at
  all (no App Group folder or lock, a file that cannot be written) are flatd's own names shown.
- A rename's answer is kept for Shortcuts and the controls only over the names kept when its request left (their
  version); names kept since (a picker's reading while the stream was down) may be newer, so they stay and flatd's
  name of that device is read once more, and that answer is kept (3).
- flatd 1.3.2: a storage error in a driver's poll or socket loop is logged and retried with a growing pause instead of
  ending the loop, so the next reading arrives by itself once storage works again (4).
- Forget removes the names file first, under the lock, and a removal that fails stops it with the pairing kept and
  Settings saying so (5).
- The phone viewer keeps a name flatd validated whole (up to 40 characters, counted as flatd counts them) and cuts a
  longer one by characters, never inside an emoji (6).
Tests: `ForgottenFlatReadingTests` (Forget after flatd's list arrived and at every step of a reading),
`LateRenameAnswerTests` (a late answer for the same device), `ForgetNamesFirstTests` (a names file that cannot be
removed), flatd's `test_modes.py` and `test_driver.py`, the viewer's
`npm run phone`.

## Follow-ups

From the renaming (2026-11-20):

- [x] The real 3D page shows a renamed device by its own name (2026-11-20, BRIDGE.md "Names"): the snapshot's
  `label` where it differs from `default_label`, else the page's own translated name, and live from the `device`
  messages the app forwards. A name is taken whole up to flatd's 40 characters. A `Device` without `default_label`
  (flatd before 1.3) keeps the page's words.
- [ ] The desktop viewer takes names from `GET /api/devices` and each snapshot, so it shows a rename after its next
  connect; handling the `device` event would make it live.
- [ ] Claude reads names through the MCP tools' `list_devices`; there is no rename tool yet (the owner renames in the
  app). Add `rename_device(id, label)` if he wants Claude to rename too.
- [ ] Deploy flatd 1.3 before an Arestia build with renaming reaches the phone (the build works with 1.2, but Rename
  then only says flatd can't rename yet).

Left from the final reviews (rounds 8 and 9, Codex gpt-6.2-astra, 2026-11-20; none blocking):

- [ ] On the owner's iPhone, the first run against the real flatd: pairing with `flatd pair`'s code, Cooking on and off
  (the NFC tag's Shortcut too), the fans with a timer, a blind dragged and stopped, the 3D tab, the Cooking, Fans and
  Blind controls in Control Center, Forget this flat and pairing again.
- [ ] A blind sent down from the 3D page while flatd is being found (reconnecting), then stopped on Home: the
  movement still goes out before Stop (the order is right, but the blind starts briefly). Give the page's blind
  commands the same per-blind newest number as Home's, check it after `readyClient()`, answer a skipped page request
  `.notPossible`.
- [ ] Two Cooking starts at once (Home and a Shortcut): the earlier one's successful answer, arriving last, can clear
  the later one's failure note. Clear only the trouble that was saved when the command was sent (its id, under the
  lock).
- [ ] Tests: a coordinator test that the page gets exactly one result per `reqId` for its own document (also across a
  reload that reuses ids while a command is in line); a two-process test of the dispatch lock on the App Group's real
  path, with a lock-acquired signal instead of timing.
- [ ] Tests: about twenty store and review tests (rounds 5 to 7) race a short `Task.sleep` against a delayed fake
  answer. A busy GitHub runner broke three of them on 2026-11-20 (the lock test, the live TLS suite's first request,
  the Forget test; each fixed since). Make the rest wait for a step they can see (a request seen, a latch) instead.

From the renaming's last review (round 4, Codex gpt-6.2-astra, SAFE; rare, not blocking):

- [ ] flatd: cancelling a Cooking commit can leave the database saying active while the live mode isn't (aiohttp keeps
  a handler running after a disconnect, so unlikely). Finish publishing a committed mode change before passing the
  cancellation on; a held-commit test through `Modes.set_mode`.
- [ ] A late PATCH answer can show an older name on Home and the 3D page until the stream catches up, and restoring
  the original name can slip past the names file's version (two clients renaming the same device while the stream is
  down). Reconcile before showing; advance the version for an accepted list even when its labels are unchanged.
- [ ] An unwritable but readable names file can hide a confirmed rename in the Blind control. Return the write's
  outcome so an accepted list can supply its own label. The mode-trouble note still uses `UserDefaults` across the two
  processes.

From the 3D tap path's eleven reviews (Codex gpt-6.2-astra, 2026-11-20; the owner: "Ship it" after round 11, build 3).
Each round's cases are fixed in the private viewer with a phone test that fails on the code before (77 tests):

- [x] A tap reaches only a device whose own drawn surface shows at the tap or on rings round it (up to 30 px, nearest
  ring first, only inside the screen, never under a control or a label); walls, the cut walls' dark tops as drawn and
  the camera's near plane all hide; fans count where drawn, not their click cylinder; nothing before the first frame;
  a touch during a glide or with a second finger anywhere is no tap; labels take their own taps; a blind button acts
  only as it read when the finger landed.
- [ ] Further rare cases are follow-ups, not blockers: constructed extreme camera poses, sub-50 ms windows, multi-step
  finger sequences. iPhone latency of the ring search (about 12 ms for 57 rays on the Mac) and native WebKit event order
  are unmeasured; read the app's `viewer` log category on the phone.

## iPhone features (IPHONE-APPS.md checklist)

- Control Center controls: yes (above). Siri and Shortcuts: yes, also the way to NFC tags.
- Home and lock screen widgets: not yet (owner, 2026-11-19).
- Live Activities: a good fit later (cooking on the lock screen with Done cooking); not built.
- Bluetooth accessory (B453). AccessorySetupKit authorizes one presence board. Core Bluetooth keeps a
  pending connection for background recognition. Presence only records and cannot change the alarm.
- Face ID or passcode for presence setup and each alarm turn-off. Share sheet, Spotlight, Maps, Calendar,
  on-device AI: none fit. The camera only reads flatd's QR code.

## Not in this repo

flatd, its contract, the flat's model and the viewer stay in private folders. The fake flatd has made-up devices
and a stand-in viewer at `/viewer`.

### Fake alarm and door checks

Use the fake pairing code for each simulator run. The fake Front door starts a 90-second entry countdown when
armed. The fake Balcony door triggers immediately in away mode, and home mode records its openings in history.
During the leaving phase the fake arms away 15 seconds after the Front door closes. It arms home after five
minutes if the door stays shut. Use `--entry-grace` to change the fake entry countdown.

Set a card directly with
`POST /fake/alarm?state=off|exiting|armed|entry|alarm`. Add `mode=home` for armed home, `armed_by=exit_timeout`
for the expiry copy, or `next=home|none|away` to stage the leaving-phase variants. The hook also accepts
`unwatched=1`, `trouble=1`, `report=0|1`, `grace=<seconds>` for entry and `late=1` for a late opening.
`POST /fake/alarm-expire` finishes the current exit timer. Use `POST /fake/door-open` to open the fake entry door
or `POST /fake/door?id=contact:door_2&leaf=closed` to close it. Use
`POST /fake/online?id=contact:door_1&online=0` to show an offline contact, including its last seen time.
Start with `--offline-contact` to get that fixture immediately. `--no-alarm` hides the card, `--alarm-report-down`
simulates missing remote alerts, and `--remote-listener` refuses disarm on the fake remote listener.
