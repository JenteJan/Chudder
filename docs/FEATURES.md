# Chudder feature guide

[Back to Chudder](../README.md) · [Installation](../INSTALL.md) · [Screenshots](../README.md#screenshots)

| I want to… | Read about |
| --- | --- |
| Watch on another screen or with friends | [Casting](#casting) · [SyncPlay](#syncplay) · [TV controls](#on-a-television) |
| Tune playback | [Subtitles](#subtitles) · [Languages](#languages) · [Windows HDR](#hdr-on-windows) |
| Make the app my own | [Settings sync](#settings-that-follow-you) · [Artwork](#artwork) · [Design choices](#design-choices) |
| Find something to watch | [Browsing and search](#browsing-and-search) · [Queues and collections](#queues-and-collections) · [Shortcuts](#everyday-shortcuts) |
| Watch offline or manage resources | [Local files](#local-files) · [Downloads](#downloads) · [Server connections and storage](#server-connections-and-storage) · [Speed](#speed) |

## Casting

Chudder casts on every platform it runs on, through whichever protocol the device on
your shelf actually speaks:

* **Chromecast** — native Google Cast on Android and iOS, a pure-Dart CASTV2 sender on
  Windows, macOS and Linux, and the Cast Web Sender on Chromium browsers. Plays through
  the Jellyfin receiver where it can and a default-receiver path where it can't.
* **AirPlay** — the real system picker on iOS and macOS, with subtitle and audio track
  switching rather than a video stream you cannot change.
* **DLNA / UPnP** — direct play with on-demand transcode when the renderer can't handle
  the subtitles, audio track or bitrate you asked for.

It starts from what you were already watching — current track, current quality, current
position — and drops the player into a remote control once connected. It will also adopt
a stream already running on a receiver instead of restarting it, and it hides audio-only
renderers when you are casting video. There is a "why can't I find my device?" panel in
the picker, because discovery is the part that always goes wrong.

A cast is not tied to the app. Close it, or let the phone go to sleep, and the TV
carries on — on to the next episode by itself, with the rest of the queue sent along.
Open the app again and it picks the session back up and follows whatever the TV is
playing, including what was skipped with the TV's own remote. Leaving a cast and
stopping one are two different buttons, because sometimes the film should keep going
without you. While casting, the volume keys and the mute button turn the television
up and down rather than the phone.

<p align="center">
  <img src="../assets/marketing/cast.gif" alt="Picking a screen on the phone, the film starting on the TV, then two players kept in step by SyncPlay" width="720">
</p>

## SyncPlay

Watching the same thing at the same time as someone who is not in the room:

* Latency-adaptive drift correction with ping reporting and a warm-up period, tuned for
  people watching over the internet rather than across a living room.
* A persisted per-user playback offset, so if your stream is reliably a second and a
  half behind someone else's, you set it once.
* Optimistic local loading on next/previous episode, so changing episode in a group does
  not stall everyone on a spinner.
* A group indicator and controls that are reachable from inside the player and from every
  screen, not just the one that thought to offer them.
* Sessions that survive a wobble. A phone that loses its connection for a moment — a
  pocket, a lift, an aggressive battery saver — rejoins the group by itself and carries on
  where the group is now.

## On a television

The whole app works from a remote, player included. Point the d-pad at something and it
responds.

* **The player answers the pad.** The selection starts on play/pause. Left and right
  scrub, up and down do volume, so the two things you reach for most are the two things
  the pad does first.
* **Scrubbing that knows what it is in.** Hold a direction and it picks up speed in
  proportion to the runtime, so crossing a two-hour film and nudging along a
  twenty-minute episode each take about as long as you would expect. The time counts
  along with you.
* **You can always get out.** Every dialog and sheet has a close button on it, because a
  remote has no Escape key and nowhere to click.
* **Nothing is out of reach.** The next-episode card, the queue, subtitles and audio,
  SyncPlay and Cast — all a few presses away.

On Android TV, the launcher's Continue watching row follows the app's row.
Accounts protected by a lock stay off the launcher, even when unlocked.

## Downloads

Downloads came with Fladder. What Chudder puts in is the time it took to make them
dependable in the case they exist for — a train, a plane, a hotel with bad wifi.

* **Your files stay findable.** You choose a folder, the download goes there, and the
  app still knows where it is next time you open it.
* **No server, no problem.** A downloaded episode plays with nothing to connect to.
  Everything the player needs comes off the device.
* **The app shows what you have.** Offline, the dashboard, favourites and the library
  fill up from your downloads instead of going blank — continue watching, next up,
  favourites, and Shows, Movies, Music and Books built from what is on disk. When the
  server comes back they fill in the rest on their own.
* **The numbers are your numbers.** Sizes and counts describe your copy: the files on
  the device, plus whatever is still coming down.
* **Asked once, if you like.** The quality prompt can remember your answer and stop
  asking; a toggle in Settings › Downloads brings the question back.
* **A Downloads tab that says what it is doing.** What is on the device, how much of it,
  at what quality, and one card for the queue — failed, waiting for wifi, paused — with
  the fix beside it. A failed download marks the tab, so you see it without looking.
* **Downloads keep up with the server.** Ask a downloaded show, album or playlist what
  is new since and fetch just that, or clear out what you have already watched.

## Local files

Open **Local files** from Downloads or Library to add individual videos or a
whole folder. Chudder looks for matches in your Jellyfin library, then tries
the filenames. You can correct a match or play a video directly from the
device without uploading it to your server.

Keep subtitle files beside the video so Chudder can find them. On Android,
the folder picker may only give Chudder access to the videos.

## Subtitles

Finding, fixing and timing subtitles happens inside the app rather than in a browser
tab on the server.

* **Find.** Search Jellyfin's subtitle providers and, with a
  [Bazarr](https://www.bazarr.media/) connected, Bazarr's too. Results are scored
  against the release you are actually playing, and mid-film the new track switches on
  by itself, with an offer to try another if it is off.
* **Fix.** Shift a file, correct its frame rate, strip the hearing-impaired lines — and
  through Bazarr sync it to the audio, translate it or clean up common errors.
* **Time.** A bar moves the subtitles earlier or later while you watch. Or type a few
  words of a line you just heard, tap as it is spoken again, and the timing comes from
  your tap.
* **Remove.** Delete a file you do not want, optionally blocking it so Bazarr does not
  fetch it again, with an undo window before anything is gone.
* **Check for drift.** Chudder can compare a subtitle file with a track inside the
  video. If lines start out in sync and gradually fall behind, **Correct while playing**
  applies the measured speed and offset without editing the server copy. On Android's
  native player, a correction made during playback takes effect on the next load.

## Languages

Audio and subtitles follow rules by the language a film or show was made in — English
audio and no subtitles for English films, Japanese audio with English subtitles for
anime, whatever your rules are. Pick something different for one show, collection or
playlist and the app offers to remember it for that one. Libraries can also be filtered
by original language, audio language and subtitle language, which the server itself
cannot do.

## Settings that follow you

Set the app up once. Every device can follow a named profile — TV, Phone, whatever you
call them — kept with your Jellyfin account, and choose which parts it takes and which
stay its own. Changes show which device made them and can be undone part by part. What
the app remembers for you, such as languages per show, hidden shows and saved library
filters, syncs across every device, profile or not, and settings also move between
devices as a file. Sign-ins never travel, and nor does anything that
only describes one device, like the download folder or the window.

For example, two devices can share the Subtitles section while each keeps its
own Home layout. Sizes and layouts that depend on the screen, like poster and subtitle
size or a library as a grid or a list, are shared between devices of the same kind: a
second phone starts out like the first, and the TV keeps its own. SyncPlay clock
correction stays local because it compensates for the timing of that particular device.

## Queues and collections

* **Edit the queue while it plays.** Play next, add to queue, look through it and
  rearrange it, with a remote as well — pick an item up, move it, put it down.
* **Collections play as collections.** Play starts at the first film you have not seen
  with the rest queued behind it, and a film started on its own queues the rest of its
  collection in release order. Pick one up later from Continue watching and the queue
  carries on.
* **The show's episodes in the player.** A panel slides in beside the picture with the
  seasons and their episodes, so changing episode does not mean leaving the film.

## HDR on Windows

On Windows, Chudder follows the display as you move the player between monitors
or toggle HDR. On an HDR display you can play a film at its original brightness,
choose Brighter, Much brighter or Daylight for a well-lit room, or switch HDR off
in the player to tone-map the film to SDR.

Chudder ships a custom Flutter engine for Windows with an HDR window surface.
With low memory mode off, the app can also use HDR frames while you browse.

## Artwork

Posters are drawn whole rather than cropped to fit their card, artwork stays cached
instead of being fetched over and over, and a picture flies from the poster you tapped
into the page it opens. The metadata editor now covers a show, its seasons and its
episodes from one place — poster, logo and backdrop for each — and a backdrop you would
rather not look at can be dropped from the rotation on this device without deleting it
from the server.

## Speed

Part of a great client for me is getting to where you want to go as quickly as possible.
That means fewer clicks and shorter waits. The changes that make the app feel faster:

* **It starts faster.** The launch work runs together rather than in a queue, and the
  first seconds go to the dashboard instead of to everything else.
* **Scrolling keeps up.** Pictures load ahead of you and appear when they arrive, so a
  quick flick through a library no longer leaves a trail of empty posters behind it.
* **Play starts sooner.** Everything the player needs travels alongside the video rather
  than after it, and pressing play no longer waits on the last thing you watched.
* **Pages arrive at once.** A film, show or library page asks for its parts together and
  draws what is above the fold first, instead of filling in a strip at a time.
* **Big libraries stay smooth.** Browsing and selecting across thousands of items does
  not get heavier the further in you go.
* **SyncPlay and Cast are ready to go.** The group and device pickers are always up to date
  with what is on the network, so you can join a session or connect to a device without
  waiting for discovery to finish.

## Everyday shortcuts

**Your headphones can run the show.** Press play on a headset, or the play key on a
keyboard, while the next-up card is on screen and the next episode starts. Press it while
a Skip Intro or Skip Credits button is showing and it skips. With neither prompt up it
plays and pauses like it always did. So you can get through the whole gap between
episodes — credits, intro, next one rolling — without reaching for the device or even
looking at it. This is the feature I miss most when I use anything else.

**Playback follows you around.** Shrink the player into a small window you can drag,
resize and pinch, and carry on browsing underneath it. On Windows the transport buttons
turn up in the taskbar preview; on Android it takes audio focus properly instead of
talking over whatever else is playing.

## Browsing and search

### Continue watching and Next up

**Taking a break from a show?** Hide it from an episode's menu. It disappears
from Continue watching and Next up across your account, including the Android TV
launcher. It comes back when a new episode is added. To bring it back sooner,
search settings for **Hidden from Next up** and choose **Show again**.

**Halfway through three episodes of the same show?** Keep the two rows separate
or turn on **Combine with Next up** to put unfinished films, episodes and what's
next in one row. Either way, **Episodes per show** gives you three choices.

| Setting | What you see of each show |
| --- | --- |
| Where you left off (default) | One card: the episode you watched last, or the next one if you finished it |
| First unfinished | One card: the earliest episode you didn't finish, or else the next one |
| Everything under way | Every episode you're halfway through, and the next one if you finished the last |

A show you haven't watched for three months leaves Home. **Keep shows on Home for**
makes that a month, a year or always.

**Prefer a quieter home screen?** Choose posters or wide cards. With **Play previews**
on, a selected wide card silently resumes from where you stopped. You can also hide
the home banner or fill it with Continue watching, Next up, recent additions,
favourites or a random selection.

### Recommendations and discovery

**Something to watch next.** At the end of a film, or the last episode of a show, the
next-up slot offers something similar you have not seen yet. Leave an episode in its
credits and it counts as watched.

**The media keys work on Windows,** next and previous included, even with the window
in the background. A show can be shuffled from its page, and leaving the app pauses a
video on a phone unless you have told it to keep playing.

**Requests that look like the library.** A Seerr Discover page is laid out like a film's
page, and the people on it open — their library page if the server has them.

**Studios are actual pages.** Click a studio and you get a grid of what they made and
what you haven't seen yet, rather than "not implemented yet".

**Search that forgives you.** Type a name and you get the person with four films in your
library before the one with a single credit. Misspell a title and it still finds it. Come
up empty and it suggests something to try instead.

## Accounts and server controls

**Signing in on a TV.** If the server has Quick Connect enabled, enter the code
shown on the TV in a Jellyfin client where you're already signed in. Once you
approve it, the TV signs in to the same account.

**Watching without updating your progress.** Open your profile settings and
turn on **Incognito mode**. Chudder stops sending playback status and stops
accepting remote playback commands. The server still receives requests for
the media you play.

**Looking after a library.** With editing permissions, open a show's editor
and select the show, a season or a single episode before changing its artwork
or metadata. For example, you can fix a missing season poster without leaving
the show's editor.

**Checking on a scan.** Administrators can open Libraries in the control panel
to follow each scan as the server reports progress. The tasks page shows
schedules and lets you start or stop a task. For missing programme listings,
you can also trigger a guide refresh from Live TV.

## Server connections and storage

**Offline means your server is unreachable.** Not "something on the network gave us an
odd answer". A proxy's error page or a hotel captive portal will not persuade the app that
everything is fine, and a single bad response will not persuade it that everything is
broken. When the server comes back the app notices on its own and carries on — no
restart, no pull-to-refresh, no waiting to find out by tapping something.

**Ready for Jellyfin 12.** Jellyfin 12 changes how a URL carries its credentials, which
catches out a client that only knows the old way — the shared WebSocket, and so SyncPlay
with it. Chudder sends both, so one build works against a 10.x server and a 12 one, and
metadata saves work on 12 as well. It is the server I run every day, so it is the one
everything here is tested against.

**Settings search.** Fuzzy search across every settings page at once, because I could never remember
which page a thing lived on.

**An image cache you control.** How big it may get, how long pictures stay, and a button
to clear it. Downloads keep their own artwork, so a show still has its poster offline.

## Design choices

A few reasons the interface works the way it does.

**Controls that stay put.** SyncPlay and Cast start sessions that outlive whatever screen
you are on — you can join a group or connect to a device before you have chosen anything
to play. So they live in the main navigation, in the same corner on every overview screen,
rather than on the one screen that happened to offer them.

**One side bar, and every tab keeps its place.** Home, libraries, Search, Downloads and
Settings sit in one bar beside every page, on a phone at the bottom. Each tab keeps the
pages you opened from it, so switching away and back puts you where you were rather
than at the top.

**One menu per item.** Whatever you long-press, right-click or hold OK on — a poster, an
episode, a download — opens the same menu, with the state buttons (watched, favourite)
at the top.

**Controls that shed rather than overflow.** The player's bottom bar works to a budget.
Play/pause is the only button it will not part with; everything else bids for the
remaining width in order of importance, and a narrow window drops the least useful
buttons instead of running off its own edge. Anything it drops is still one tap away in
the options sheet.

**One shape per row.** Posters are one shape, scroll arrows sit at the ends of the row
and on the artwork rather than floating beside it, and banners are not cropped to fit a
grid they were never meant for.

**Show pages you don't get lost in.** This one came straight out of frustration. I kept
opening a series, going into a season, into an episode, and then having no idea how to
get back to the season I actually wanted — or how to tell where I was. So moving between
seasons and episodes is direct now, the header takes up far less room, a phone opens the
page at the title instead of somewhere below the fold, and the things you can actually
watch come first.

**Playback always has a face.** Anything making sound has a player attached to it — full
screen if that is where you were, and the small one you can browse underneath otherwise.
Pausing whatever is playing is never more than a tap away.

**SyncPlay wraps around your evening, not the other way round.** You join and leave groups
around whatever you are watching. Ending a session drops the syncing and leaves the film
running.

**Notices in one place.** Messages arrive top centre on every device, in the same surfaces
as the rest of the app, so you know where to look.

**Icons that read as what they do.** A handful of the originals never quite landed for me
— I would look at one and have to think about what it meant, which is one thought too
many. Those got changed. Entirely a matter of taste, and exactly the sort of change that
is easier to make in your own fork than to argue for in someone else's.

**Its own look.** A blue accent, art-derived backgrounds, and a drawn cheese wedge for an
icon. Chudder is a distinct app and should not be mistaken for Fladder at a glance —
that matters both for you and out of respect for the original.

[Back to the feature guide](#chudder-feature-guide) · [Back to Chudder](../README.md)
