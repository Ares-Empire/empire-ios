# App Store Connect: privacy answers, TestFlight test information, what is missing

**Written 2026-10-24** (brief E6). The facts behind every answer: `ares-empire/docs/PRIVACY.md` (what each service
stores, where, how long, who else gets it). The pages: `https://www.ares-empire.de/privacy` (English),
`/datenschutz` (German), `/imprint`, `/impressum`; they answer 404 until the owner approved the text and the lead
filled the placeholders.

## In the projects (done)

- **Privacy manifests** `PrivacyInfo.xcprivacy` in each app folder and each widget folder (folder-synchronized, so
  they land in the bundle by themselves; `scripts/new-app-project.py` creates the baseline for a new app). No
  tracking, no tracking domains. Checked 2026-10-24 on Release builds for iPhone: every `.app` and `.appex` contains
  its manifest, and each binary imports only the required-reason APIs its manifest declares (2026-10-25, brief G1:
  `CA92.1` for the app's own language setting in every app, `1C8F.1` in both widgets, which read the app's language
  choice from their App Group; `nm` on Release builds of Aresus and Aresium):

  | Bundle | Collected (App Functionality, no tracking) | Required-reason APIs |
  |---|---|---|
  | Ares Empire | Email Address, Name, User ID, Device ID, Customer Support | UserDefaults `CA92.1` (language), `1C8F.1` (App Group) |
  | Aresium | Email Address, Name (optional), Customer Support (linked); Other User Content (unlinked) | UserDefaults `CA92.1` (theme, language), `1C8F.1`; File timestamp `C617.1` (moving an older per-account store over, brief 22) |
  | Aresium widget | none (reads the app's saved figures) | UserDefaults `1C8F.1` (the app's language) |
  | Arestemis | Email Address, Name, User ID, Device ID, Search History, Other User Content, Customer Support | UserDefaults `CA92.1`, `1C8F.1` |
  | Aresus | Email Address, Name, User ID, Device ID, Customer Support | UserDefaults `CA92.1`, `1C8F.1` |
  | Aresus widget | User ID (fetches with the shared login) | UserDefaults `1C8F.1` (the app's language) |
  | Arestoteles | Email Address, Name, User ID, Other User Content, Customer Support | UserDefaults `CA92.1`, `1C8F.1` |
  | Arestia | Email Address, Name, Customer Support (only from Contact & support; Arestia has no account, `docs/ARESTIA-APP.md`) | UserDefaults `CA92.1` (language, appearance, local network asked), `1C8F.1` (its own App Group: device names, language) |
  | Arestia controls | none (Control Center; they talk only to flatd on the home network) | UserDefaults `1C8F.1` |

  To check again after a change, run both commands on each Release executable, including the widget's
  executable under `PlugIns` when the app has one. The second command reads Objective-C method names,
  which do not show as undefined imports.

  ```sh
  nm -u "$binary" | grep -E "NSUserDefaults|stat|getattrlist|mach_absolute_time|Volume.*Capacity|activeInputModes"
  otool -v -s __TEXT __objc_methname "$binary" | grep -E "NSUserDefaults|systemUptime|Volume.*Capacity|activeInputModes"
  ```

  Picker timings use `ContinuousClock` for Debug recording. The Aresium app and widget Release executables
  have no `systemUptime` selector. Xcode's Organizer can also generate a privacy report from an archive.
- **Encryption:** `ITSAppUsesNonExemptEncryption = NO` in each app's `Info.plist` (only HTTPS through Apple's
  frameworks), so uploads skip the export-compliance question.
- "Customer Support" is the *Contact & support* form (brief E5). If an app ships without it, drop that entry from its
  manifest and its form.

## App Privacy (App Store Connect → the app → App Privacy)

For every app: **"Do you or your third-party partners collect data from this app?" Yes.** For each data type below:
*linked to the user's identity:* **Yes**, except Aresium's Other User Content (**No**); *used for tracking:* **No**;
*purposes:* **App Functionality** only.
**Privacy Policy URL:** `https://www.ares-empire.de/privacy` (a German localization, if added, gets `/datenschutz`).

| App | Data types to tick (App Store Connect's names) |
|---|---|
| Ares Empire | Contact Info → Email Address, Name · Identifiers → User ID, Device ID · User Content → Customer Support |
| Aresium | Contact Info → Email Address, Name (optional) · User Content → Customer Support, Other User Content (unlinked) |
| Arestemis | Contact Info → Email Address, Name · Identifiers → User ID, Device ID · Search History · User Content → Other User Content, Customer Support |
| Aresus | Contact Info → Email Address, Name · Identifiers → User ID, Device ID · User Content → Customer Support |
| Arestoteles | Contact Info → Email Address, Name · Identifiers → User ID · User Content → Other User Content, Customer Support |
| Arestia | Contact Info → Email Address, Name · User Content → Customer Support (only who writes to support; the flat's devices and commands go only to the owner's own service on the home network, never to the Empire) |

Why these and not others:

- **User ID:** the Empire account id, carried by the login token on every request. **Device ID:** the APNs device
  token the push service keeps per account (only the apps with notifications).
- **Search History (Arestemis):** the hunt's search is stored on the server. **Other User Content:** Arestemis's
  "About you", own application text and match states; Arestoteles's edits and quick notes.
- **Name:** optional when an account is created in an app (Create account on the login screen, 2026-10-25); the
  account server keeps it, the owner sees it when approving.
- **Not collected:** location
  (Arestemis's places are where to search, not where the phone is; IP addresses are not used for location),
  diagnostics (no crash or analytics SDK), contacts, photos, purchases, browsing history.
- **Aresium contact and bank submissions (B382).** Contact & support sends the message, reply email and optional name.
  These are linked because the email identifies the sender. A bank name or file layout is sent only on request,
  is kept up to 12 months and is collected as unlinked Other User Content for App Functionality. The optional
  disclosure exception does not apply.
- **Aresium's camera and photos: nothing collected** (brief 31, 2026-10-27). Import → Scan receipt uses the camera
  through Apple's document scanner (`NSCameraUsageDescription`: "The camera scans your receipts. The photo stays on
  this iPhone and is not kept."); Choose photo uses Apple's photo picker, which needs no access to the photo library.
  The receipt is read on the iPhone (Vision), only the read lines are kept in the phone's store, never the image, and
  nothing is sent. So Photos or Videos stays unticked, and the privacy manifest is unchanged (no new required-reason
  API).
- **Aresium and Financial Info.** Bank files, payments and categories are processed and stored on the iPhone, so
  they do not count as collected.
- **Groq** (Arestemis's AI check) is a processor working for the app's function; its data is already covered by the
  types above.
- **[the owner to decide] Arestoteles and "Sensitive Info":** the vault holds political views, which Apple counts as
  sensitive. While only the owner uses the app (internal TestFlight), the form is not needed; before anyone else gets it,
  tick *Sensitive Info* as well, or keep the app private.

## TestFlight → Test Information

Fill once per app (the same for every build); *What to Test* is written per build. Needed for **external** testers;
internal testers (App Store Connect users, up to 100) need no Beta App Review.

| Field | Value |
|---|---|
| Feedback Email | the owner's email (the owner file, see ares-empire `docs/PRIVACY.md`) |
| Privacy Policy URL | `https://www.ares-empire.de/privacy` |
| Marketing URL | empty (the hub needs a login), or `https://www.ares-empire.de` |
| Contact (Beta App Review) | The owner, the owner's email (the owner file, see ares-empire `docs/PRIVACY.md`), phone: **[the owner]** (entered in App Store Connect only, never here) |
| Sign-in required | **Yes**: the demo login below |
| Review notes | "Every Ares Empire app needs an approved Ares account; accounts are created in any of the apps (Create account on the login screen) or on www.ares-empire.de and approved by the developer; Settings → Account deletes the account. The demo account is approved and has access to this app. Push notifications go through the developer's own push service." (+ the app's line below) |

Beta App Description (English; German in brackets for a German localization):

- **Ares Empire:** "The Ares Empire hub on the iPhone: your provinces on the ring with their live status, the
  chronicle, and each province's app one tap away." (*Der Ares-Empire-Hub auf dem iPhone: deine Provinzen im Ring mit
  ihrem aktuellen Stand, die Chronik und die App jeder Provinz mit einem Tipp.*)
- **Aresium:** "Personal finances from bank and PayPal exports: spending by month and category, receipts read on the
  iPhone, import from the share sheet, home-screen widgets." (*Persönliche Finanzen aus Bank- und PayPal-Exporten:
  Ausgaben nach Monat und Kategorie, Belege auf dem iPhone gelesen, Import über das Teilen-Menü, Widgets für den
  Home-Bildschirm.*)

**Aresium's Test Information for the first App Store version.** *Sign-in required* **No**, no demo account; feedback email and privacy policy
as in the table above (German localization `https://www.ares-empire.de/datenschutz`); a description in de-DE and en-US
(sorts the bank file's payments into categories and adds them up, everything stays on the iPhone, no account; CSV,
CAMT and MT940 from Files, the share sheet or a drop; receipts read with the camera; money paid back linked). Review
notes: no account and no sign-in, nothing about the money is sent; the quickest way to see every screen is **Start
tour** on the first screen (made-up data, not saved); Import data reads a CSV, CAMT or MT940 export from a German bank or
PayPal. Scan receipt reads on the iPhone and keeps no photo. Review can try the lock and Contact & support in
Settings, in German or English. Tap the ARESIUM band at the bottom of a screen to switch to the red appearance. Beta App Review takes no attachment, so no sample
file is sent (the tour replaces it). Each build's *What to Test* (de-DE, en-US): import your bank's file ("How do I get
my file?"), check the categories, tell us what was unclear; feedback through TestFlight's screenshot or Settings →
Contact & support; after confirming an unknown bank file, the person can choose to send its format. External group **"Tester"**
(feedback on; public link on since 2026-11-03, capped at 20 testers: the link is in App Store Connect and is never written into a repo). Build 18 submitted 2026-11-02 and approved the same day. Build 21 submitted 2026-11-03 (its What to Test starts with the monthly average and the fixed costs, then the text above). Build 22 submitted the same evening with the same text (the tour's new step for the fixed costs). Build 26 submitted 2026-11-07 (What to Test starts with ZIP and Excel files, more shops sorted and the message-tap fix of build 24, then the text above; builds 24 and 25 were internal only). **The first build with brief 387** must say in its What to Test: past months' expenses can go down, because money put into savings and investments no longer counts as spent; it stands under "Not counted" at the end of each month (de: "Die Ausgaben vergangener Monate können sinken: Geld, das du sparst oder anlegst, zählt nicht mehr als ausgegeben. Du findest es am Ende jedes Monats unter „Nicht gezählt“.").
- **Arestemis:** "Flat hunting: set a search, start the hunt, and get every new listing from WG-Gesucht,
  Kleinanzeigen, Immowelt and ImmoScout24 that an AI checked against your whole search, with an application text ready to copy."
  (*Wohnungssuche: Filter festlegen, Suche starten und jedes neue Angebot von WG-Gesucht, Kleinanzeigen, Immowelt
  und ImmoScout24 bekommen, das eine KI gegen deine ganze Suche geprüft hat, mit einem Bewerbungstext zum Kopieren.*)
- **Aresus:** "The status of the Ares Empire's services and the sync runs of its computers, with widgets and a
  notification when something breaks." (*Der Zustand der Dienste von Ares Empire und die Sync-Läufe seiner Rechner,
  mit Widgets und einer Mitteilung, wenn etwas ausfällt.*)
- **Arestoteles:** "A reader and editor for a personal knowledge vault: positions, topics, mechanisms and events,
  searchable in English and German." (*Lesen und Bearbeiten einer persönlichen Wissenssammlung: Positionen, Themen,
  Mechanismen und Ereignisse, durchsuchbar auf Deutsch und Englisch.*)

- **Arestia:** "The owner's flat: fans with timers, blinds, cooking and the flat in 3D, through his own service on the
  home network; Siri, Shortcuts and Control Center." (*Die eigene Wohnung: Ventilatoren mit Timer, Rollos, Kochen und
  die Wohnung in 3D, über den eigenen Dienst im WLAN; Siri, Kurzbefehle und Kontrollzentrum.*) It works only with the
  owner's flatd on his home network, so no reviewer could use it: internal TestFlight only (owner, 2026-11-19: "just
  me").

### App Store → App Review Information (Aresium)

Leave Sign-in required off and the Marketing URL empty. Both Aresium web roots open the login page.
Use [Aresium support](https://aresium.de/kontakt) as the Support URL. Attach the
[made-up bank file](app-review/aresium-tour-bank.csv), generated once from `TourData.vrBankCSV` for 30 November 2026.

**Review notes**

> Aresium is a personal finance dashboard that runs on the iPhone. Aresium has no bank connection, moves no
> money and gives no financial advice. It reads only bank or PayPal files you choose to import. It processes
> those files on the iPhone and keeps the financial data there. No account or sign-in is required.
>
> Tap **Start tour** on the first screen to try the dashboard with made-up data. To try the import, save the
> attached sample to Files, tap **Import data**, then choose the file. Aresium reads CSV, CAMT XML, MT940,
> Excel (.xlsx) and supported bank exports in ZIP archives. After import, choose categories to see the payments
> grouped and totalled. The optional receipt scanner reads on the iPhone and keeps no photo.

### The demo login (the lead makes it)

Only needed once an app goes to other people (App Store or external testers): builds for the owner alone use internal
testing, which Apple does not review (owner, 2026-10-25). Never the existing test account (Claude's own).

1. Sign up at `https://www.ares-empire.de/signup` with an extra address on the owner's domain that forwards to him
   (owner, 2026-10-25: e.g. `review@example.com`; his own address is his own account).
   Password from a generator, kept only in the Keychain item `empire-review-account` and in App Store Connect.
2. Confirm the email, then approve the account (Empire app → Approvals, or the PocketBase admin UI). In the admin UI
   set `services` to `empire` plus the app under review (`arestemis`, `aresus`); nothing else.
3. Give it something to show: Arestemis a paused hunt with a broad search started once, so matches exist (as with the
   test account on 2026-10-24); the Empire app's ring fills from its services.
4. Enter user name and password under *Sign-in required*. Keep the account while builds are reviewed; remove its
   services when no review is pending.

**Arestoteles and Aresus** hold only the owner's own data and let in only their owner (`EMPIRE_ALLOWED_USERS` in each
server, 2026-10-25), so a demo account gets 403 there. **Aresus** (and Aresync) stay the owner's own tools and never go to
others (owner, 2026-10-25): internal TestFlight only. Arestoteles likewise for now. **Aresium** needs no demo account. All finance data stays on the iPhone.

## Missing before the App Store

1. **Delete your account inside each app** (App Review Guideline 5.1.1(v)): Aresium and Arestia have no account. In the
   apps with an Ares account, this was built 2026-10-25 (brief F2): Settings →
   Account → *Delete Ares account* (password, confirmation, `DELETE …/users/records/<id>`, logged out everywhere) and
   *Leave <app>*; the servers' deletions run from the account server (brief F1, `ares-empire/docs/ACCOUNTS.md`). The
   privacy policy says so (live 2026-10-25). Optional: the same on the website (a page on the hub); the policy also
   names deletion by email.
2. **Arestemis and the portals' terms** (Guideline 5.2.2: an app may show a third-party service's content only when
   that service's terms allow it). Arestemis reads WG-Gesucht, Kleinanzeigen and Immowelt without permission
   (`Arestemis/CLAUDE.md`: "scraping is against their terms") and shows their text and photos. Fine for private
   TestFlight use; a public App Store release needs permission or a different source. **[the owner]**
3. **Support URL** (required on the App Store page): each app's own contact page (2026-11-01), German for the German
   store page, English `/contact` otherwise: Aresium `https://aresium.de/kontakt`, Arestemis
   `https://www.ares-empire.de/arestemis/kontakt`, Ares Empire `https://www.ares-empire.de/kontakt` (also the Empire's
   general contact, so Aresus and Arestoteles, which have no page of their own, use it too).
4. **EU trader status** (App Store Connect → Business, required for EU distribution under the Digital Services Act):
   **[the owner]** declares himself a non-trader (private, non-commercial), or a trader, whose address and phone number
   Apple then shows on the App Store.
5. **The pages online:** done 2026-10-25 (`/datenschutz`, `/privacy`, `/impressum`, `/imprint`; Settings opens them).
   When an app opens to people besides the owner, its section goes into the policy first (`ares-empire/docs/PRIVACY.md`).
6. Per app on the App Store page: age rating questionnaire, category, screenshots, copyright line; for Arestemis and
   Aresus the time-sensitive notification entitlement is justified by "a new flat listing / a service is down".
