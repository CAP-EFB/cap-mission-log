# Mission Log

An offline iPad app for the CAP Observer Mission Log kneeboard card, published as **Aircrew Mission
Log** (in beta on TestFlight). It autosaves on the device and prints a two-page mission log to PDF
(long logs can add a continuation page). The web version that ran at missionlog.io is retired; that
address is now the app's landing page, with the TestFlight sign-up and the privacy policy (`site/`).

## What it does

It follows WMIRS: a **mission** (Mission No., Name and Symbol, e.g. 27-T-3852 / A31) holds **air
sorties** (Sortie No., e.g. A0009). The tabs are **Missions**, then the sortie's phases **Brief → Fly →
Debrief → Close**, with **Notes** and **Sketch** as tools at the end.

- **Missions** — the first tab, a native iPadOS list. At the top, a card for the current sortie (its
  mission underneath). Its button says where the sortie stands and opens that tab: Brief until a brief is
  entered, Fly until the flight log has entries, Debrief until the debrief has entries, then Close. Below, Open and Closed missions, newest first. Tapping a mission
  only expands it to its air sorties; adding a sortie makes it current. Swipe a sortie for
  Copy and Delete; long-press a mission for Mission details, Add sortie and Close/Reopen. A sortie row
  shows Flying, Signed or Closed. The sortie name in the header opens a native popover to pick the mission's current sortie; it stays on the same tab. The +
  button adds a mission from WMIRS (number required; symbol, name and date optional), then offers to add its first sortie.
  Mission details can close a mission once it is closed in WMIRS. Tapping a sortie opens its current stage; its actions
  menu can instead make it current without leaving Missions. Deleting a mission, sortie or log entry offers Undo.
- **Adding a sortie** — the WMIRS Air Sortie Add/Edit fields: Sortie No. (the next one is suggested),
  Sortie Type (the WMIRS list), Tail No., Call Sign, Dep. and Dest. Airport (the next sortie starts from the last one's destination). A mission's next sortie
  copies the crew, frequencies, nav aids and search area from its last one. Brief…Close open once a
  sortie is open.
- **Brief** — native (BriefScreen.swift), the same section-and-done pattern as Debrief: its sections down the left
  (Sortie, Crew, Brief, Aircraft and the rest), each with an icon, a done check and a line of what is there, under a
  progress bar; the picked section's fields on the right and an icon-only Mark done button whose green
  wipe counts down while the checkmark draws itself before moving to the next. Everything on the CAPF 104 briefing pages: the sortie's WMIRS fields (Sortie Objective, Area
  of Operations, ETD/ETE), crew (MP, MO, MS, AP, RO, PAX) with each seat's CAPF 104 qualification boxes and
  the crew contact, the aircraft (type, TAS, colour, owner, fuel, home base, equipment), Sortie Objectives,
  Deliverables, Actions To Be Taken and Route Of Flight, altitude and airspeed with their restrictions,
  safety (separation, alternates, MTRs, hazards, other aircraft and ground teams), current and forecast
  weather, flight plan and risk assessment with special instructions, the briefer and FRO, the search
  area (corners, entry and exit points, ForeFlight FPL import), the planned column of the
  SAR worksheet (CAPF 104a), frequencies (including Air/Ground, Air/Air, base, base telephone and required
  radio checks) and nav aids.
- **Adding and copying** — in the iPad app, Add mission and Add sortie are native form sheets in the app's
  colours (a centred card the keyboard does not push around). Copy (a sortie's swipe or long-press on
  Missions) adds a copy straight away, with the next number, without a
  form and without leaving the page: the whole brief, crew, aircraft, frequencies, nav aids and search
  area; checkpoints, times, observations, notes, sketches, the track and the debrief start empty. The open
  sortie is tagged Current in every sortie list.
- **Fly** — a moving map (Sectional, Topo or Terrain) between the header and the tab bar, following the
  aircraft, with the track, checkpoints, ForeFlight plan and search area on it. Over the map on dark glass:
  the position (grid, cell, accuracy) and OPS status top left; a next-flight-action card plus grouped Flight and Search
  checkpoints down the right. Completed flight phases collapse away. Search events can repeat, and a checkpoint can be
  marked Not used. Logging stamps UTC time and position, reports whether the position is live GPS, carried forward or
  pending, and opens a Hobbs keypad (with tach at Engine Start and Shut Down). Zoom and centre; OPS check, a flag-issue
  button and Log are bottom left. Observations stay drafts until they have text or a photo. Log slides up one
  chronological timeline of entries, observations (up to six photos each) and OPS checks; tapping an OPS row edits it.
  Tapping the header's position opens Fly centred on the aircraft.
- **Notes** — a lined page filling the screen (shrinking above the keyboard), with tools for the air:
  **Stamp** puts the UTC time, CAP grid and position at the cursor; quick entries (Ops normal, Radio check,
  Contact, Freq change, Weather, Turbulence, Sighting) add a stamped line in one tap; **Dictate** turns
  speech into text (in the iPad app with Apple's speech recognition, on the iPad where it can; in a
  browser where it offers speech); **Scan text** (iPad app) reads a printed briefing or NOTAM with the
  document camera and adds the text. A line and word count and the real save state show what is there.
- **Sketch** — a sketch pad filling everything between the header and the tab bar, with its tools
  (backgrounds, Undo/Redo, Clear, pages) in a row of the header. Each page is a canvas you pan and zoom,
  anchored to a piece of the map around the search area (Web Mercator pixels at zoom 12, about 330 km
  square). Its background is a layer under the drawing: endless graph paper (Grid), white (Plain), the FAA
  sectional, the USGS topographic map, or Esri's shaded relief with lakes and rivers (Terrain). Switching
  background keeps the drawing where it is, so a sketch made on the grid lands on the chart in place.
  - In the iPad app the drawing is PencilKit: Apple's tool palette (pens, marker, pencil, eraser, lasso,
    ruler, colours), pressure and tilt, palm rejection, Undo/Redo. The canvas takes the fingers (two to
    move, or one with Only Draw with Apple Pencil on) and reports its pan and zoom on every frame; the
    web map under it follows.
  - In a browser, lines are kept in latitude and longitude, with a hand tool, three pens and an eraser.
  - Each page's PDF picture is the view on screen. Saved offline maps work here too.
  - Pages drawn before 1.35.0 on fixed-size paper keep that page (grid or plain); a map for one starts a
    new page.
- **Flight track** — recorded from Engine Start to Shut Down (in the iPad app also in the background), with
  REC in the header while it records. Shown on the chart (Sectional, Topo or Terrain) with each checkpoint marked by its Fly button
  icon, over the ForeFlight plan the search area was filled from (dashed, waypoints named on tap); summed
  up on Debrief, and exportable as GPX.
- **Aviation data on Topo and Terrain** — the sectional prints its own; on the topographic and terrain
  maps (Fly and the sketch pad) the FAA's open aviation data is drawn over the chart: Class B, C, D and
  surface E airspace and special use airspace in sectional colours, public airports (private strips when
  zoomed in), navaids, and low-altitude reporting points and waypoints, named as the chart zooms in. The
  CAP grid is on every chart. The data comes from the FAA's Aeronautical Data Delivery Service in 1°
  squares, is kept on the iPad, refreshed after 28 days, and saved with a sortie's offline maps.
- **Offline maps** — Menu › Offline maps saves the Sectional (and, if wanted, Topo and Terrain) around the
  search area, entry and exit points and ForeFlight route, 10 nm around them, in the app's own storage
  (IndexedDB, not in backups). The chart and sketch pad use saved tiles first, then the network, then a
  saved tile from a zoom level or more up, enlarged. A sectional saved more than 56 days ago is flagged
  for a fresh save. Deleting a sortie deletes its maps; tiles are shared between sorties.
- **Debrief** — in the order of the WMIRS Air Sortie Debrief: Flight Plan Closed, ATD/ATA (Engine Start
  and Shut Down) and the checkpoint times, Hobbs and tach end/start/total with Hobbs In Area and To/From,
  fuel and oil used, cost and receipt #, then Summary, Results/Deliverables, Weather Conditions and Remarks
  (with WMIRS's character limits), Sortie Effectiveness and the reason if not successful, Wing Paid,
  attachments and documentation, and the debriefing officer. The CAPF 104a actual column and search
  effectiveness follow.
- **Close** — sign the sortie off (printed name, CAPID, UTC date/time and a signature), then Close sortie.
  Closing checks required sign-off fields and invalid or over-limit Brief/Debrief fields first. A closed
  sortie is read-only until reopened from this page. Closing a mission's last open sortie offers to close
  the mission and export a backup. Share signed log (PDF) is here too, and **CAPF 104 (PDF)**: the CAP's own
  fillable form (`vendor/capf104.pdf`) with every field filled in from Missions, Brief, Notes and Debrief by
  pdf-lib, the layout unchanged and the fields still editable. The bundled blank form is the Dec 21
  edition with its owner-password encryption removed (it opens without a password and permits form
  filling), because pdf-lib cannot write to an encrypted file.
- **GPS** — live position, accuracy, CAP sectional grid and lat/long cell in the header, once the open
  sortie has its first checkpoint. Switch Live GPS
  off in Settings to save battery.
- **Send sortie to crew** — Menu → Send sortie to crew shares only the
  current sortie by AirDrop, Messages or Mail. The crew member saves it to Files and uses Menu → Import
  backup; it joins their copy of the mission (matched by mission number) as its own sortie, with the
  sign-off left for them to complete.
- **Output** — Print / Save PDF. On iPad this builds a PDF and opens the share sheet (Save to Files or
  Print); on a computer it uses the browser print dialog. The PDF includes the WMIRS brief and debrief fields. Also JSON backup/import and a sortie-log CSV.
- **Disclaimer & terms** — shown on first use and must be accepted to continue; available afterwards
  from the menu.
- **Feedback** — Menu → Send feedback opens the feedback form (https://forms.gle/EBEkXN8LNWNPL8VG7).
- **Offline** — the app carries all its files, so it works with no signal. Maps work offline where they were saved (see Offline maps). Data never leaves the iPad unless you export it.

## Install on the iPad

1. Install **TestFlight** from the App Store.
2. Open [missionlog.io](https://missionlog.io/) on the iPad, tap **Join the TestFlight beta**, then **Install**
   **Aircrew Mission Log**.
3. When prompted, allow **Location** if you want GPS. (Settings → Privacy & Security →
   Location Services must be on. On a Wi-Fi-only iPad the fix comes from Wi-Fi positioning and
   may be coarse; cellular iPads have a real GPS receiver.)

Logs from the retired web version stay in the browser storage of the iPad it ran on. Opening the old
home-screen icon shows missionlog.io, which offers them as a backup (**Export my logs**); import that with
**Menu → Import backup** in the app. Deleting the icon deletes the logs.

The app starts in **Dark**. Menu → Settings → Appearance can switch it to Light, or Auto to follow the
iPad’s appearance.

## Data and backups

Logs are stored in IndexedDB, with a localStorage mirror as a fallback. There is no account and
no server; nothing is uploaded. Autosave runs about half a second after each change.

Deleting the app deletes its logs. Export a JSON backup after each
mission from **Menu → Export backup**, and save the PDF to Files. Settings shows when the last backup
was exported. The JSON backup can be re-imported on the same or another iPad. Photos are compressed to at most 1600 px and are
included in both the backup and the PDF.

## Printing

**Menu → Print / Save PDF**, then choose **Save to Files** or **Print** in the share sheet. The PDF has:

1. Mission/crew/frequency block, flight times and totals, the flight log table and OPS checks.
2. Notes, sketch, observations (including photos) and the certification/signature block.

The layout is tuned for US Letter portrait; a long flight log can add a continuation page.
The app icon and emblem appear in the app header and on printed headers.

## Development

Mission Log is a native iPad app in SwiftUI (iOS 16 and later), with no web view and no third-party
packages. Open `ios/App/App.xcodeproj` in Xcode and run the **App** scheme on a simulator or an iPad.

### Files

| File (in `ios/App/App/`) | Purpose |
| --- | --- |
| `AppState.swift`, `Model.swift` | The document (missions, sorties, settings), its blank records and readers |
| `NativeKit.swift` | The store (`state.json` plus seven daily snapshots), track recorder, PencilKit pad, dictation, scanning, forms, the Missions list |
| `Shell.swift` | Header, tabs, forms and actions |
| `BriefScreen.swift`, `Debrief.swift`, `Notes.swift`, `Fly.swift`, `Sketch.swift` | The screens |
| `Charts.swift`, `Aviation.swift`, `Location.swift` | Chart tiles and their cache, FAA airspace on Topo and Terrain, GPS and the CAP grid |
| `Pdf.swift`, `capf104.pdf` | The mission log PDF and the CAPF 104, filled in from the CAP's blank form |
| `Files.swift`, `Menu.swift` | Backups, CSV, GPX, FPL import, opening files; menu, settings, help, terms, offline maps |
| `Services.swift` | OPS reminders, the Live Activity, the recorder, after each save |
| `WebMigration.swift` | Brings over logs kept by versions before 2.0 (the web view's storage), once |
| `icons/` | The header logo and map artwork |
| `site/` | missionlog.io: the landing page with the TestFlight sign-up, and the privacy policy. `sw.js` removes the retired web app from iPads that cached it; `rescue.js` offers the logs it left there as a backup |

### Native features

- **OPS check reminder:** a local notification at the next OPS check time while the sortie is running
  (after Engine Start, before Shut Down), so it reaches the crew in ForeFlight or on the Lock Screen.
- **Open in Mission Log:** `.fpl` flight plans (ForeFlight → Send To) fill the search area, and `.json`
  backups or shared sorties (AirDrop, Files) import directly.
- **Live Activity:** from Engine Start to Shut Down the Lock Screen shows the phase, time since wheels up,
  the next OPS check and the CAP grid. The widget is `ios/App/SortieActivity/`.

**TestFlight / App Store:** `scripts/testflight.sh` builds the release app and uploads it to App Store
Connect (app "Aircrew Mission Log", bundle ID `io.missionlog.app`, team `G3Q54YD3D3`). The store version
is `MARKETING_VERSION` in the Xcode project; the build number is the UTC date and time, so each upload
is higher. `--no-upload` builds the signed package only. The privacy policy is `site/privacy.html`,
published at https://missionlog.io/privacy.html.

App ID: `io.missionlog.app`. Location, camera and photo permission texts are in `ios/App/App/Info.plist`.

## Deployment

`main` holds the source. The app ships through TestFlight (`scripts/testflight.sh`, above).

missionlog.io is served from the **`gh-pages`** branch root (`CAP-EFB/cap-mission-log`). It carries
`site/`: the landing page with the TestFlight sign-up, the privacy policy, and what is left of the retired
web version: `sw.js`, which clears its cached copy from iPads that had it, and `rescue.js`, which finds the
logs it left behind and offers them as a backup. Keep both. `./deploy-pages.sh` replaces everything on
`gh-pages` except `CNAME` and `.nojekyll` with `site/` and pushes it; it stops while the page still has the
placeholder TestFlight link.

## Trademark note

This is a personal mission-log tool, not an official Civil Air Patrol product. It is not affiliated
with or endorsed by Civil Air Patrol, Inc. CAP names and emblems are trademarks of Civil Air Patrol,
Inc.; this app uses its own airplane icon, not the CAP emblem.

PDF generation uses [jsPDF](https://github.com/parallax/jsPDF) and
[jsPDF-AutoTable](https://github.com/simonbengtsson/jsPDF-AutoTable), both MIT licensed.
