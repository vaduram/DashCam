# DashCam

An iPhone app for a dash camera with a Novatek chip (written for the LAMAX T10). It lists the recordings on the
camera's card with their pictures, plays them straight from the camera, downloads them to the phone, deletes them
from the camera, and changes the camera's settings.

The app talks to one address only, the camera's (`192.168.1.254`). It has no analytics and no third-party code.
Downloaded recordings stay in `Documents/Recordings` on the phone, which the Files app shows under "On My iPhone".

## Which cameras

The app speaks one protocol, Novatek's. LAMAX names no chip for its cameras, so the app each camera comes with is
the only sign of what it speaks: LuckyCam carries Novatek's name in its package (`com.ntk.LuckyCam`), and the T10
that comes with it answers Novatek's commands.

| Camera | The app LAMAX names for it | This app |
|---|---|---|
| T10 | LuckyCam | works, tried on the camera |
| T8 | LuckyCam | not tried |
| F10 GPS 4K, S8 Dual | Viidure | not tried |
| N10 GPS 3in1, S9 Dual | KaCam | not tried |
| C11 GPS 4K | Aoni's (`cn.anc.aonicardv.roaddrive`) | not tried |
| T6 | HQBKiNG | not tried |
| N4 | none on its product page | not tried |
| T3, T4 | their pages list no Wi-Fi | cannot work |

Which protocol the cameras of the other four apps speak is not known here. A camera that speaks another one never
answers this app, and Connect keeps looking for it.

## Connecting

Connect asks the camera until it answers, so the iPhone may join the camera's Wi-Fi before the tap or after it,
from Control Center too. The question it repeats (`cmd=2016`) changes nothing on the camera, and the app goes on
only while it is on screen.

With the name and the password of the camera's Wi-Fi typed in once (Camera's Wi-Fi on the Camera tab), Connect
asks iOS to join that network, and iOS may ask you first. Start recording does the same before it reaches for
the camera. What iOS answers tells only that it took the request, so the app goes by the camera's reply. The
network is the app's for the time it is on screen: iOS drops it once the app has been away for a while and
never joins it on its own, and the app takes the iPhone off it after Done, when the camera records again. The
password lies in the keychain. Without a saved Wi-Fi you join the camera's network in Settings yourself.

The camera's Wi-Fi has no internet, and iOS may move the iPhone from it to another network it knows within
seconds; a car's Wi-Fi did so about ten seconds after every join. Nothing reaches the camera from there. While you
use the camera, turn Auto-Join off for that network (Settings, Wi-Fi, the network's info button). The app says at
once when the iPhone is on no Wi-Fi, and each `net` line of the log carries the address the iPhone holds on Wi-Fi:
on the camera's network it begins with `192.168.1.`.

## How it talks to the camera

The camera runs the Novatek Wi-Fi command set: `http://192.168.1.254/?custom=1&cmd=<number>` answers in XML, and
its file server hands out the files over plain HTTP. The commands come from Novatek's *NT9666x Wi-Fi Command User
Guide* (2016/4/6).

The camera lists its files only in playback mode, and it does not record there. The app therefore stops the
recording when it connects and starts it again when you tap Done or leave the app, also when the camera was idle
before. If it cannot reach the camera at that moment, it says so on the Camera tab, and keeps saying so after a
restart of the app until the recording runs.

The camera gets one request at a time, and commands and downloads share one socket. While a file downloads or a
clip plays from the camera, the app sends nothing else, the heartbeat included. A clip plays from the camera only
after a tap on Play; the app closes its own socket first, because the player opens its own.

## Protected recordings

The camera keeps some clips out of the loop recording: the one running when the G-sensor feels an impact, the one
you protect with the camera's button, and the 30 seconds the parking mode records after an impact. The app marks
a clip as protected when its file is read-only or lies in a folder named `RO`, `EMR`, `EVENT` or `LOCK`, and as a
parking clip when the folder is named `PARK` or `PARKING`. The LAMAX manual names no folder, so the names are a
guess from other Novatek cameras; the read-only mark is what the command set documents. Filters appear only for
the kinds the card holds.

The camera refuses to delete a read-only file, and the command set has no command to unlock one. Formatting the
card in the camera deletes the protected clips too.

## Settings

The Settings screen shows the camera's own menu. The camera lists its items and their choices (`cmd=3031`), its
movie sizes (`cmd=3030`) and the choices in force (`cmd=3014`), so the screen differs from one model to the next.
Items the app knows get a readable name; any other shows the camera's name. A change goes out at once and the
camera stores its menu after each (`cmd=3021`).

The camera takes menu commands in movie mode with recording and live view stopped. The app puts it there while
the Settings screen is open and returns it to playback mode afterwards.

The command set can set the camera's clock but not read it, so the app offers to set it from the iPhone and
cannot show what the camera has. Formatting the card, the factory reset and the Wi-Fi password are left to the
camera's own buttons.

## Log

The app writes down what it does, one line per event:

- every request to the camera: what it asked, the answer and its size, how long it took, and the system's error
  with its code when nothing came;
- a download: its start, every tenth of the file, and at the end the response headers and the bytes that arrived;
- how a request travelled when that tells something: a new socket with both addresses, the time to connect and
  to the first byte;
- the video player: its states, the reason it waits, how much of the clip it holds, the bytes it fetched, and
  the entries of its own error and access logs;
- every change of the iPhone's network, with its address on Wi-Fi, and every request to iOS to join the
  camera's Wi-Fi with its answer;
- the app's own steps: connecting and leaving, going to the background, the number of files in each folder of
  the card, the camera's menu, and every alert it showed;
- what you did: every tap on a button, swipe, switch, choice, filter and tab, with the recording it was about,
  and every screen as it comes on and goes;
- an action the app does not carry out, with the state that decided it.

The lines of what you did begin with `user`. A tap on a greyed-out button and scrolling leave no line. The
controls inside the video player show as the player's lines. Of sharing, only the Share button under a downloaded
recording leaves a line; the share sheet is the system's.

The document button at the top of the Camera tab opens the log with the newest lines at the bottom. The share
button there sends it as a text file.

The log is `Library/Caches/DashCam-log.txt`, outside the Files app and the iCloud backup. It holds the newest
10 000 lines and leaves the phone only when you share it. It names the recordings, whose names carry the time
they began, the addresses on the camera's Wi-Fi and that Wi-Fi's name; its password and the content of a
recording never get into it.

## Layout

- `Packages/DashCamCore`: the protocol, the file list, the menu, the folder of downloaded recordings, the log.
  Pure Swift, no UI.
- `iOSApp`: the SwiftUI app, the network transport and the downloader.
- `project.yml`: the Xcode project is generated from it with XcodeGen and is not in the repository.
- `design`: the drawing of the app icon and the script that renders it.

## Build on a Mac

```
bash scripts/mac-update.sh <team ID> <bundle ID>
open DashCam.xcodeproj
```

The team ID stands on developer.apple.com/account under Membership details. A bundle ID can be registered by
one team only, so a signed build needs one of your own, for example `com.example.dashcam`; without it the
project keeps `app.dashcam.recordings`. The script keeps both outside the repository, so later runs need no
argument. The team needs a paid Apple Developer Program membership: the app carries the Hotspot Configuration
capability for joining the camera's Wi-Fi, which a free account cannot sign.

`-demo` as a launch argument runs the app against a camera in memory; `-screen camera` or `-screen downloads`
opens that screen.

## TestFlight

```
bash scripts/mac-testflight.sh
```

The script pulls and regenerates the project as `scripts/mac-update.sh` does, archives the app and uploads the
archive to App Store Connect. It reaches Apple with the account signed in to Xcode (Settings, Accounts), so no
password or key is kept for it. The archive also shows in Xcode's Organizer, where Distribute App uploads it by
hand.

An upload needs Xcode 26 or later, a team with a paid Apple Developer Program membership, and an app record in
App Store Connect with the bundle ID the project was given.

The repository carries what App Store Connect asks of an upload:

- the app icon (`design/icon.svg`, rendered to `iOSApp/Assets.xcassets`);
- `iOSApp/PrivacyInfo.xcprivacy`: the app collects no data, and it names the two kinds of system calls Apple
  wants a reason for, the dates and sizes of files in the app's own folders and the app's own settings;
- the statement that the app has no encryption of its own (`ITSAppUsesNonExemptEncryption`);
- a build number that rises by itself: `scripts/mac-update.sh` sets it to the number of commits. App Store
  Connect refuses a build number it already holds, so every upload needs a new commit. The first line of the
  log names the build.

## Tests

```
swift test --package-path Packages/DashCamCore
```

## On the camera

Confirmed on a LAMAX T10: Connect lists the recordings, and the rows get their pictures (`cmd=4001`).

Not confirmed yet. Check in this order, and share the log when a step fails: it holds the requests around the
failure.

1. A download completes and plays. If it breaks off, the alert tells how much arrived and the system's reason
   with its error code.
2. Play on a clip plays it straight from the camera. If nothing plays within 30 seconds, the screen says to
   download the clip and shows the reason. Try the player's full-screen button too, here and on a downloaded
   clip: the video must keep playing.
3. The camera's display shows it stopped recording, and Done starts it again.
4. A clip the camera protected shows the Locked badge, and the Protected filter appears. Note the folder the
   camera keeps such clips in, and the one for parking clips.
5. Delete from the camera removes the file; the camera may refuse the request in the form the app sends it
   (`str=A:%5C...`).
6. Settings lists the camera's menu, a change holds after the camera restarts, and recording starts again after
   Done.
7. Set from iPhone sets the camera's clock.
8. Leaving the app while connected starts the recording again, also from the Settings screen.
9. A long download is not cut off: the camera may drop the Wi-Fi when the heartbeat stops.
10. The first Connect after the installation: iOS asks for the local network, and the app goes on by itself
    once you allow it.
11. Connect tapped while the iPhone is on another Wi-Fi or on none: the app keeps looking, and lists the
    recordings a few seconds after the iPhone joins the camera's Wi-Fi.
12. With the camera's Wi-Fi saved in the app, Connect moves the iPhone to it, and Done moves it back to its
    usual network.
13. With the iPhone off the camera's Wi-Fi and the warning that the camera may not be recording on screen,
    Start recording joins the Wi-Fi again and starts the recording.

By Novatek's guide the camera's file server also answers a browser: `http://192.168.1.254` in Safari, on the
camera's Wi-Fi, should list the card (not tried on the T10). A clip that plays there shows that the camera hands
files out to an iPhone.
