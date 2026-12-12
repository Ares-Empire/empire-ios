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
  | Aresium | Email Address, Name, Customer Support (Contact & support; left off the App Store label under the optional-disclosure exception, brief 402: App Privacy below), Other User Content (unlinked) | UserDefaults `CA92.1` (theme, language), `1C8F.1`; File timestamp `C617.1` (moving an older per-account store over, brief 22) |
  | Aresium widget | none (reads the app's saved figures) | UserDefaults `1C8F.1` (the app's language) |
  | Arestemis | Email Address, Name, User ID, Device ID, Search History, Other User Content, Customer Support | UserDefaults `CA92.1`, `1C8F.1` |
  | Aresus | Email Address, Name, User ID, Device ID, Customer Support | UserDefaults `CA92.1`, `1C8F.1` |
  | Aresus widget | User ID (fetches with the shared login) | UserDefaults `1C8F.1` (the app's language) |
  | Arestoteles | Email Address, Name, User ID, Other User Content, Customer Support | UserDefaults `CA92.1`, `1C8F.1` |
  | Arestia | Email Address, Name, Customer Support (only from Contact & support; Arestia has no account, `docs/ARESTIA-APP.md`) | UserDefaults `CA92.1` (language, appearance, local network asked, confirmed turn-off key ID, presence verification time, stop reason and pending cleanup), `1C8F.1` (its own App Group: device names, language) |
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

**Arestia Bluetooth (B453).** With the owner's consent, AccessorySetupKit authorizes a specific presence
board. Core Bluetooth uses the central background mode to answer signed challenges while the iPhone is
locked. The local service records recognition for the trial. The presence data stays on the phone and
the owner's box. The app requests no location access. The existing app defaults declaration covers local
verification history and key cleanup. No additional data is collected by the developer.

## App Privacy (App Store Connect → the app → App Privacy)

For every app: **"Do you or your third-party partners collect data from this app?" Yes.** For each data type below:
*linked to the user's identity:* **Yes**, except Aresium's Other User Content (**No**; Aresium's only type); *used for
tracking:* **No**; *purposes:* **App Functionality** only.
**Privacy Policy URL:** `https://www.ares-empire.de/privacy` (a German localization, if added, gets `/datenschutz`).
Aresium has its own pages from version 1.1 on (App Store and TestFlight, 2026-12-10): `https://aresium.de/privacy`, German
`https://aresium.de/datenschutz`.

| App | Data types to tick (App Store Connect's names) |
|---|---|
| Ares Empire | Contact Info → Email Address, Name · Identifiers → User ID, Device ID · User Content → Customer Support |
| Aresium | User Content → Other User Content (not linked) |
| Arestemis | Contact Info → Email Address, Name · Identifiers → User ID, Device ID · Search History · User Content → Other User Content, Customer Support |
| Aresus | Contact Info → Email Address, Name · Identifiers → User ID, Device ID · User Content → Customer Support |
| Arestoteles | Contact Info → Email Address, Name · Identifiers → User ID · User Content → Other User Content, Customer Support |
| Arestia | Contact Info → Email Address, Name · User Content → Customer Support (only who writes to support; device state, motion schedules, readings queries, commands and turn-off and presence key enrolments are exchanged only with the owner's flatd) |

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
- **Aresium's Contact & support: left off the App Store label** (brief 402, owner, 2026-12-06), but listed in the
  privacy manifest, which lists every data type the app sends and the server keeps. Without a login the form sends the
  person's name, the email to answer to, the message, the app and iOS version and the language to the account
  server's `contact` collection, which keeps them. Apple lets an app leave such data off the label when it meets
  every condition of the optional-disclosure exception
  (https://developer.apple.com/app-store/app-privacy-details/ → Optional Disclosure), and the form meets each:
  - *Not used for tracking*, and *not for advertising, marketing or other purposes*: the message is mailed to the
    owner only so he can answer it (`ares-empire/docs/PRIVACY.md` → Aresium); the app has no analytics or ads.
  - *Rare, optional, not the app's main use*: Settings → Help → Contact & support, only when the person decides to
    write; Aresium works fully without it.
  - *Typed by the person into the app's own form, clear what is sent*: the sheet (`Shared/Support/SupportSheet.swift`)
    has the Topic, the Message and the Name and Email box, and the line under that box shows the values sent with
    them: "Sent with your message: Aresium 1.0 (32) · iOS 27.0 · iPhone · English." The app, version
    and phone come from the function that writes the message's footer (`ContactMessage.details`), the language from
    the one sent; `SupportContactTests` checks the line against the request.
  - *The person's name shown prominently in the form with the other data*: Name is a required field at the top of
    that box; Send works only with a name (`SupportForm.canSend`, `ContactMessage` refuses a message without one).
  - *Chosen by the person each time*: each message goes only on a tap on Send; nothing is sent again by itself.
  If the form ever loses one of these (the name made optional, a message sent without a tap), Email Address, Name and
  Customer Support (linked) go back on the App Store label (the privacy manifest lists them either way).
- **Aresium's bank sends: Other User Content, not linked.** "Help Aresium learn your bank" (a bank's name and its
  file's layout) and "Tell us about your bank" (the name of a bank the guide does not know) go after a tap on Send
  (tried again by themselves later if that try fails, `BankOutbox`) and are kept up to 12 months. They stay on the
  label: they are anonymous on purpose and carry no name of the sender, so the exception's name condition can't be
  met. Not linked, as nothing in them identifies the sender. They carry the bank's name and the layout only: the app
  and the server take a layout with a header only when its date and money columns carry recognisable header labels
  (brief 404), so a payment row or a title line never goes as a header; the app version and language in the request
  are discarded before saving and left out of the owner's emails. So Aresium's label reads "Data Not Linked to You: User
  Content"; "Data Not Collected" would also need these two sends off it.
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
as in the table above, Aresium's own pages since 2026-12-10 (`https://aresium.de/privacy`, German `https://aresium.de/datenschutz`); a description in de-DE and en-US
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
[made-up bank file](app-review/aresium-tour-bank.csv), generated once from `TourData.vrBankCSV` for 30 November 2026,
as [a ZIP](app-review/aresium-tour-bank.zip): App Review attachments can't be CSV (pdf, doc(x), rtf, pages, xls(x),
numbers, zip, rar, plist, crash, jpg, png, mp4, avi), and Aresium reads a bank's CSV inside a ZIP.

**Review notes** (the owner's wording, 2026-12-06: drag and drop, the unknown bank)

> Aresium is a personal finance dashboard that runs on the iPhone. Aresium has no bank connection, moves no money
> and gives no financial advice. It reads only bank or PayPal files you choose to import. It processes those files
> on the iPhone and keeps the financial data there. No account or sign-in is required.
>
> Tap Start tour on the first screen to try the dashboard with made-up data. To try the import, save the attached
> sample to Files, tap Import data, then choose the file, or drag and drop it into the app. Aresium reads CSV,
> CAMT XML, MT940, Excel (.xlsx) and supported bank exports in ZIP archives. If Aresium doesn't know the bank, it
> shows the first payments as it read them and asks whether they look right; if not, it tries another reading or
> lets you pick the columns yourself. After import, choose categories to see the payments grouped and totalled.
> The optional receipt scanner reads on the iPhone and keeps no photo.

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

## App Store page (Aresium)

**1.0** was written 2026-12-06 (brief 397); the owner read it the same day: German subtitle with Bank-Export, a section on where
the data stays, no bank's name in the screenshots (owner, 2026-12-06). **Entered in App Store Connect as a draft on
2026-12-06** (version 1.0, with the owner's OK, through `scripts/asc.py`): both languages' description, keywords,
promotional text, subtitle, support and privacy URLs, the copyright, Finance, the age rating (4+), the six
screenshots per language and the review notes. Then entered too: the App Review contact (the owner's, in App Store Connect only), the ZIP attachment (through the
web page; the API answered 500 to a CSV), and manual release (the owner releases 1.0 after approval). On the web page too: the price (free, all countries), the
availability (174 countries and regions, all but China mainland, which needs an ICP filing number; new countries
included), and the App Privacy answers as in → App Privacy (Other User Content, not linked, App Functionality, no
tracking), published 2026-12-07 with the owner's yes (Apple's Publish declares them correct). Content rights
(App Information): uses third-party content with the rights to it (the OpenStreetMap places list under ODbL and the
fonts, credited in Fonts & licences; set through the API, 2026-12-07). **Submitted for review on 2026-12-07** (build 33,
`reviewSubmissions` through the API, the owner's yes after his test of build 33); release stays manual. The numbers in brackets are characters, counted by script; Apple's limit is in the first
column. The keywords stay under 100 counted either way, characters or UTF-8 bytes (an umlaut is two bytes). Support
URL, privacy policy and the review notes: above.

**First update** (prepared 2026-12-09): the promotional texts below are live since 2026-12-09 (Apple lets them change
without a version). The new description and the six captioned screenshots go in with the update's version, since a
live version's description can't change; the owner approved the texts on 2026-12-09 (short sentences along the
screenshots' six points). Their drafts are in `drafts/aresium-app-store/store-text/` (local, git-ignored). Entered in
App Store Connect's version 1.1 on 2026-12-10: the description, What's New (the owner's OK the same day) and the six
screenshots per language in the 6.7/6.9-inch set (`APP_IPHONE_67`), replacing 1.0's six. Name, subtitle, keywords and
copyright are 1.0's, unchanged so far. **1.1 (build 34) submitted for App Review on 2026-12-10** (`reviewSubmissions`
through the API, the owner's yes), release manual; approved 2026-12-11 05:41 and **released 2026-12-11** (the
owner's yes; `appStoreVersionReleaseRequests` through the API, `READY_FOR_SALE` at once). A new version copies the review notes and contact but **not the
review attachment**: attach `app-review/aresium-tour-bank.zip` again to each version's `appStoreReviewDetail`
(`appStoreReviewAttachments` through the API works for the ZIP) before submitting, since the notes point to it. **1.2 (build 35)**, created
2026-12-11 through the API: description = 1.1's plus one line for the Accounts page, What's New one line per language,
the seven screenshots per language (`07-accounts` new), the review ZIP attached again; the owner tried build 35 on the
phone, then **submitted for App Review on 2026-12-11** (the owner's yes, also to release it once approved), release
manual.

| Field (limit) | en-US | de-DE |
|---|---|---|
| Name (30) | Aresium (7) | Aresium (7) |
| Subtitle (30) | Expenses from your bank files (29) | Ausgaben aus dem Bank-Export (28) |
| Promotional text (170) | See where your money goes, from the file your bank already gives you. No sign-in, no bank connection: your payments stay on your iPhone. (136) | Sieh, wohin dein Geld geht, mit der Datei, die dir deine Bank ohnehin gibt. Ohne Anmeldung, ohne Bankzugang: Deine Buchungen bleiben auf deinem iPhone. (151) |
| Keywords (100) | `finance,spending,income,money,tracker,categories,statement,household,receipt,cash,csv,camt,mt940` (96) | `haushaltsbuch,finanzen,einnahmen,kontoauszug,umsätze,kategorien,fixkosten,beleg,bargeld,csv,mt940` (97; 98 bytes) |
| Copyright | 2026 Ares Empire | 2026 Ares Empire |

The keywords repeat no word of the name or subtitle (App Store search joins the fields) and name no other app or bank.
Left out on purpose: "budget" (Aresium sets no budgets), "Excel" and "PayPal" (brand names; the description may name
the files it reads).

**Description, en-US** (first update; 1,128 of 4,000):

```text
Aresium turns the file your bank already gives you into a clear picture of your money.

Private
No sign-in, no bank login, no Aresium server. We never see your payments, and the app sends nothing on its own.

Your month at a glance
Income, expenses and the result, month by month. Transfers between your own accounts and savings don't count as spending.

Any bank's file
Import CSV, CAMT, MT940, Excel or ZIP from your bank or PayPal. Step-by-step help for common German banks. Nothing is added twice.

Sorted automatically
Aresium sorts your payments into the categories you choose. Correct one, and it remembers that shop.

Every shop over time
See what a shop or a category costs you, month by month.

Fixed costs and your average
See what a month costs you before any extras.

Paid back
Shared a bill? Link the money paid back, and only your share counts.

Also
• Receipts read with the camera; the photo isn't kept
• Cash entries, search and widgets
• Face ID lock
• Export and restore all your data
• English and German

Aresium doesn't move money and gives no financial advice. Tap Start tour to try it with made-up data.
```

**Description, de-DE** (first update; 1,324 of 4,000):

```text
Aresium macht aus der Datei, die dir deine Bank ohnehin gibt, einen klaren Blick auf dein Geld.

Privat
Keine Anmeldung, kein Bankzugang, kein Aresium-Server. Wir sehen deine Buchungen nie, und die App sendet nichts von selbst.

Dein Monat auf einen Blick
Einnahmen, Ausgaben und die Summe, Monat für Monat. Überweisungen zwischen deinen eigenen Konten und Erspartes zählen nicht als Ausgabe.

Die Datei jeder Bank
Importiere CSV, CAMT, MT940, Excel oder ZIP von deiner Bank oder PayPal. Schritt-für-Schritt-Hilfe für die gängigen deutschen Banken. Nichts kommt doppelt dazu.

Automatisch sortiert
Aresium sortiert deine Buchungen in die Kategorien, die du wählst. Korrigierst du eine, merkt es sich das Geschäft.

Jedes Geschäft im Verlauf
Sieh, was dich ein Geschäft oder eine Kategorie kostet, Monat für Monat.

Fixkosten und dein Durchschnitt
Sieh, was dich ein Monat kostet, bevor etwas dazukommt.

Zurückgezahlt
Eine Rechnung geteilt? Verknüpf das zurückgezahlte Geld, und nur dein Anteil zählt.

Außerdem
• Belege mit der Kamera lesen; das Foto wird nicht gespeichert
• Bargeld eintragen, Suche und Widgets
• Sperre mit Face ID
• Alle Daten exportieren und wiederherstellen
• Deutsch und Englisch

Aresium überweist kein Geld und gibt keine Finanzberatung. Mit „Tour starten“ probierst du es mit erfundenen Daten aus.
```

Every feature named is in 1.0; the sections follow the screenshots' order. 1.0's own description stays live until the
update ships; its text is in this file's history.

**Category:** Finance (primary), no secondary.

**Age rating** (App Information → Age Rating; the questionnaire as Apple updated it in 2025). Every answer is None or
No, which gives 4+:

- In-app controls: Parental Controls No, Age Assurance No.
- Capabilities: Unrestricted Web Access No, User-Generated Content No, Messaging and Chat No, Advertising No.
- Mature themes: Profanity or Crude Humor, Horror/Fear Themes, Alcohol, Tobacco, or Drug Use or References: None.
- Medical or wellness: Medical or Treatment Information None, Health or Wellness Topics No.
- Sexuality or nudity: Mature or Suggestive Themes, Sexual Content or Nudity, Graphic Sexual Content and Nudity: None.
- Violence: Cartoon or Fantasy Violence, Realistic Violence, Prolonged Graphic or Sadistic Realistic Violence, Guns or
  Other Weapons: None.
- Chance-based activities: Simulated Gambling None, Contests None, Gambling No, Loot Boxes No.

Two answers could be read otherwise:

- **Unrestricted Web Access: No.** Settings → About opens the privacy policy and the imprint in Apple's in-app browser
  (`Shared/Design/InAppBrowser.swift`). These are fixed pages of the Empire's own site, with no address field to type
  into; the app is no browser. Apple means apps in which people can go to any web address.
- **User-Generated Content and Messaging and Chat: No.** Contact & support, "Tell us about your bank" and "Help
  Aresium learn your bank" send a message, a bank's name or a file's layout to the developer only. Nobody else sees
  them, and the app shows nothing from other people.

If App Store Connect asks a question not listed here, the answer is None or No as well: Aresium shows only the
person's own payments, the tour's made-up data and the app's own texts.

**Screenshots** (first update, made 2026-12-10, in version 1.1 since 2026-12-10; `01-month` retaken 2026-12-11 from 1.2's code for the Accounts row, `07-accounts` added the same day): 6.9-inch, 1320 × 2868 portrait (an iPhone 17 Pro
Max simulator on iOS 27.0), which covers every iPhone in App Store Connect. Seven per language that tell one story in
this order, each a screen in a phone frame under a caption: [`app-store/aresium/en/`](app-store/aresium/en/) and
[`app-store/aresium/de/`](app-store/aresium/de/). (1.0 has six plain screens, no frame and no captions; they are in
this folder's history.)

| File | Caption (en / de) | What it shows | Launch arguments (besides the sample's) |
|---|---|---|---|
| `01-month.png` | See where your money goes / Sieh, wohin dein Geld geht | Numbers, the start screen, dark: last month's result, Income and Expenses, the Accounts row (1.2), every month before | none |
| `02-import.png` | Your bank’s file, sorted automatically / Die Datei deiner Bank, automatisch sortiert | An import's result line (new · already there · sorted · not sorted) over the Categories layout | `-layout categories -sampleImportResult` |
| `03-private.png` | Private. We never see your payments. / Privat. Wir sehen deine Buchungen nie. | Settings in the light look: Your data on this iPhone, "Your payments are kept only on this iPhone and in its backup", Lock with Face ID | `-openSheet settings`, light |
| `04-shop.png` | What a shop costs you, month by month / Was dich ein Geschäft kostet, Monat für Monat | A made-up restaurant's page (Restaurant Fiktiva): its eight payments, the months in a graph and as rows | `-layout numbers -sampleCategory "Eating out" -sampleMonth <last month> -openName "Restaurant Fiktiva"` (German: `Essen gehen`) |
| `05-fixed-costs.png` | Your fixed costs, a month and a year / Deine Fixkosten, im Monat und im Jahr (owner, 2026-12-10) | The fixed costs page, Expenses: seven contracts with their amount and next date, "€946 a month", "€11,358 a year" | `-sampleMadeUpNames -openFixedCosts expenses` |
| `06-paid-back.png` | Shared a bill? Only your share counts. / Geteilte Rechnung? Nur dein Anteil zählt. | A payment's page: a made-up holiday house for four in Travel (€480), three made-up friends' €120 each paid back and linked, "Your share, €120.00, counts as spent." | `-sampleSharedBill -sampleCategory Travel -sampleMonth <last month> -samplePhoneTransaction Ferienhaus` (German: `Reisen`) |
| `07-accounts.png` | Every account, month by month / Jedes Konto, Monat für Monat (owner, 2026-12-11) | The Accounts page (1.2), dark, at last month: the balance graph rising month by month with last month's point marked, today's total ("€11,012 on 11 December" when taken), the month's card (Result, Savings & investing, On the accounts "From €8,580.21 to €9,477.25"), two accounts at the month's end with their change: "Bank" (€7,877.25, +€697.04) and a made-up savings account "Savings" / "Sparkonto" (€1,600.00, +€200.00: €200 a month moved from Bank, sorted as Own transfers, no opening balance, so the total is shot 01's) | `-sampleSavingsAccount Savings -layout numbers -openAccounts <last month>` (German: `Sparkonto`) |

Why these screens: Settings shows the privacy point in the app's own words and has no sign-in anywhere; it is also the
set's one light screen. The tour's file names four real companies among its contracts (a phone company, a transport
company, two streaming services), so screen 5 runs with `-sampleMadeUpNames`, which imports them under made-up names
and sorts them as the tour does; the tour itself keeps its file. The payment lists were left out for the tour's real
supermarkets. Screen 6's holiday house and its three paybacks come from `-sampleSharedBill` (both in `PhoneSample`).
Screen 7 shows the tour's one account, named "Bank" (`-sampleAccountName`, below). The fourteen show only made-up names
(Restaurant Fiktiva, Fiktiv Hausverwaltung, Ferienhaus Fiktivberg, Lena, Jonas and Mia Fiktiv, Bank) and category names.

The look follows aresium.de's front page (aresium `src/web/login-page.ts`): near-black (`#08090c`), its faint grid, a
soft dark-red glow (`196, 36, 58`), the screen in the site's phone frame (metal rim, black bezel, corners 14% of the
screen's width), and above it the caption in Space Grotesk semibold, white, at most two lines, centred. All fourteen
have one font size, the largest at which the widest line fits (100 px of 1320 now); the line breaks are set in the
script's `shots()`.

Only made-up data: the tour's bank file (`TourData`) through the DEBUG sample arguments; `-sampleTourOnly` (brief 397)
leaves out the sample's fixed-date February files, so the months are the tour's nine, `-sampleTick travel` sorts the
holiday flat, and `-sampleAccountName Bank` names the account without a bank's brand (the tour's file is a VR Bank
layout; owner, 2026-12-06). Made again with `python3 scripts/app-store-screenshots.py` (Bash sandbox off, about
5 to 7 minutes; it builds, makes and deletes its own simulator, keeps the plain screens in `build/app-store/raw/`,
captions them with headless Chrome, replaces both folders and writes a contact sheet to `build/app-store/`); with
`--captions-only` it captions the plain screens again without a build or simulator, for new wording. Retaken 2026-12-11 from 1.2's code
(66c9be5): only `01-month` changed (the Accounts row); `06-paid-back` differed only by the glass Done button's
shading from run to run, so 1.1's images were kept. `07-accounts` added 2026-12-11 (from 28a4649): that run's 01–06
differed from the kept images only by noise (14 pixels of `en/01-month` by 1 of 255, `06-paid-back`'s Done button), so
those were kept. Its second account came the same day (`--only 07` takes and captions that shot alone).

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
   done 2026-12-06: non-trader (a free app, no purchases or ads, published as a private person; owner, 2026-12-06),
   so no address or phone number on the store page. Charging for an app, adding purchases or ads would make him a
   trader: then the declaration changes first.
5. **The pages online:** done 2026-10-25 (`/datenschutz`, `/privacy`, `/impressum`, `/imprint`; Settings opens them).
   When an app opens to people besides the owner, its section goes into the policy first (`ares-empire/docs/PRIVACY.md`).
6. Per app on the App Store page: age rating questionnaire, category, screenshots, copyright line; for Arestemis and
   Aresus the time-sensitive notification entitlement is justified by "a new flat listing / a service is down".
   Aresium: written in → App Store page (Aresium) above, the screenshots in `docs/app-store/aresium/`, made
   again with `python3 scripts/app-store-screenshots.py` (brief 397); waits for the owner to read them.
