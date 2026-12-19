<h1 align="center">
  <img src="icons/production/chudder_store_icon.png" alt="" width="144"><br>
  Chudder
</h1>

<p align="center">
  <strong>One Jellyfin client. Every device. Every day.</strong><br>
  Windows · macOS · Linux · Android · Android TV · iOS · Web
</p>

<p align="center">
  <a href="https://github.com/JenteJan/Chudder/releases/latest"><strong>Download Chudder</strong></a> ·
  <a href="https://jentejan.github.io/Chudder/">Try it in your browser</a> ·
  <a href="INSTALL.md">Installation</a> ·
  <a href="#screenshots">Screenshots</a> ·
  <a href="#features-at-a-glance">Feature checklist</a> ·
  <a href="docs/FEATURES.md">Full feature guide</a> ·
  <a href="https://github.com/sponsors/JenteJan">♡ Sponsor Chudder</a>
</p>

<div align="center">

[![Latest release](https://img.shields.io/github/v/release/JenteJan/Chudder?label=download&color=2E7BE9)](https://github.com/JenteJan/Chudder/releases/latest)
  [![Downloads](https://img.shields.io/github/downloads/JenteJan/Chudder/total?color=2E7BE9)](https://github.com/JenteJan/Chudder/releases)
  [![Get it on Obtainium](https://img.shields.io/badge/Obtainium-add%20app-2E7BE9?logo=android&logoColor=white)](https://apps.obtainium.imranr.dev/redirect?r=obtainium://add/https://github.com/JenteJan/Chudder)
  [![License: GPL v3](https://img.shields.io/badge/License-GPLv3-blue.svg)](LICENSE)

</div>

Chudder is my take on [Fladder](https://github.com/DonutWare/Fladder), a cross-platform
[Jellyfin](https://jellyfin.org/) client. Watch together with SyncPlay, cast to your TV,
take shows offline and choose which settings follow you from screen to screen.

<p align="center">
  <a href="https://github.com/JenteJan/Chudder/releases/download/v0.16.0/Chudder-Widescreen.mp4">
    <img src="assets/marketing/chudder-glass.webp" width="800" alt="Chudder in Glass, showing casting, SyncPlay, subtitle selection, settings sync and Windows HDR">
  </a><br>
  <a href="https://github.com/JenteJan/Chudder/releases/download/v0.16.0/Chudder-Widescreen.mp4"><strong>Download the showcase with sound</strong></a> · 38 seconds · 1080p · 31 MB
</p>

## Why I made Chudder

I wanted one Jellyfin client I could use everywhere.

At my desk I wanted proper HDR playback. On the couch I wanted to be able to do
everything with the TV remote. I wanted to cast from my phone when visiting friends
and use SyncPlay to watch a film with someone hours away. And after getting everything
just the way I liked it, I really didn't want to do it all over again on the next device.

Apparently, that's quite a lot to ask for. 😅

I already used Fladder every day. Every so often I'd catch myself thinking
*“I wish it did this slightly differently.”* So I started changing things.

I wanted HDR support on Windows. Flutter didn't support it.

So naturally, Chudder now ships with its own
[custom build of the Flutter engine](docs/FEATURES.md#hdr-on-windows) with HDR support.

This was supposed to be a few small tweaks to Fladder.

I use Chudder every day across all my devices, and I test the features I build by hand.
That's how a lot of the smaller changes happen. I'll sit down to watch an episode,
notice something that takes three presses when it could take one, and there goes my evening.

I'm building my idea of the perfect Jellyfin client. If you've been looking for the
same things I was, I hope Chudder becomes the one you reach for every day, too.

## Opinionated, but it's your client

I have strong opinions about how this app should work. I also believe you should
get to disagree with me. Whenever I think a feature might not be for everyone,
I make it a setting.

As you can imagine, there are quite a few settings by now. Thankfully there's
**fuzzy settings search**, because even I forget where I put things.

I've put just as much thought into the defaults. If you sign in, press play and
never open the settings page, I want you to have a great time too.

### Set it up once, then choose what follows you

Say you've finally got your subtitles just right. You want those preferences on
every screen, but you'd like a different home screen on the TV and your own player
settings on the desktop.

With **settings sync**, you can do exactly that. Save a named profile to your
Jellyfin account and choose which sections each device shares and which it keeps
to itself. You can see which device made a change and undo it section by section.

Some things follow you even across profiles. Pick a language for a particular
show on your phone and Chudder remembers it when you sit down at the TV.

[Explore settings sync](docs/FEATURES.md#settings-that-follow-you) ·
[Language preferences](docs/FEATURES.md#languages) ·
[Artwork](docs/FEATURES.md#artwork)

## I'm impatient, so Chudder has to be fast

If I press play and the film hasn't started a second later, I'm already wondering
what's taking so long.

And if the picture starts stuttering because my PC is busy with something else
or I'm running low on video memory (VRAM), there's a good chance I'll spend the
rest of the evening figuring out why.

That's how I've ended up spending **hundreds of hours on performance optimisation alone**.

I've worked on keeping playback smooth under load and getting that first frame
on screen sooner. For example, Chudder gets the next video ready while it finishes
up with the last one. When you're scrolling through a big library, it loads artwork
ahead of you so the posters are there when you get to them.

Your hardware, network and server still have a say, especially when Jellyfin has
to transcode.

At a second saved per film, I should break even in a few hundred thousand films.
I'm counting on you lot to help with that.

[What makes Chudder faster](docs/FEATURES.md#speed) ·
[HDR on Windows](docs/FEATURES.md#hdr-on-windows)

## From the first play to the next episode

### Movie night, even when you're miles apart

With [SyncPlay](docs/FEATURES.md#syncplay), Chudder measures connection delay
and adjusts playback when you drift apart. If one device is consistently a little
behind, you can set an offset once. When everyone else calls it a night, you can
leave the group and keep watching.

### Hand the film over to the TV

[Cast](docs/FEATURES.md#casting) from where you left off. Chudder supports
Chromecast, AirPlay and DLNA, depending on your device. The detail I care about
here is the difference between **leaving** a cast and **stopping** it.
Sometimes I want to put my phone away and let everyone else finish the film.

On the [TV itself](docs/FEATURES.md#on-a-television), left and right on the
remote scrub through the video. Hold a direction and the speed scales with
the runtime, so crossing a two-hour film doesn't take all evening.

### Take the next few episodes with you

[Download a show](docs/FEATURES.md#downloads) before you leave, watch offline
and let your progress catch up when you're connected again. Your downloaded
shows keep their artwork too.

### The little thing I miss most in other players

When **Skip Intro** appears, the play button on my headphones skips the intro.
When the next episode card appears, that same button starts the episode.
The rest of the time it just plays and pauses.

I can get through the credits, into the next episode and past the intro without
once fishing my phone out of my pocket.

[More shortcuts](docs/FEATURES.md#everyday-shortcuts) ·
[Queues and collections](docs/FEATURES.md#queues-and-collections) ·
[Browse the full feature guide](docs/FEATURES.md)

## Features at a glance

A few favourites that are easy to miss. You can turn a quiet film up to **200%**,
blur upcoming episodes to avoid spoilers, or hold the spacebar to speed through
a recap. Open any section for more, or jump to the [detailed guide](docs/FEATURES.md).

Some options depend on your device, player, server or media. The desktop and
mobile apps have more playback controls than the browser.

<details>
<summary><strong>Sound & music</strong> · Quiet dialogue, loud explosions and late nights</summary>

- ✓ **Volume boost** up to 200% in the native apps. Search settings for **Maximum volume**. Above 100%, loud scenes can distort.
- ✓ **Dialogue boost** to lift voices over music and effects on stereo and surround tracks.
- ✓ **Reduce loud sounds** to tame sudden explosions when everyone else is asleep.
- ✓ **Audio delay per output** so your Bluetooth headphones and soundbar each remember their own timing.
- ✓ **Output selection** with automatic fallback when your preferred device disappears.
- ✓ **Surround passthrough** for supported receivers, with control over which formats get passed through.
- ✓ **ReplayGain** for music and film loudness matching when the server provides measurements.
- ✓ **Adjustable crossfade** between songs that leaves consecutive tracks on the same album alone.
- ✓ **Synced lyrics** you can tap to jump straight to that line of the song.
- ✓ Start an **Instant Mix** from an artist or album and let Jellyfin pick the music.

</details>

<details>
<summary><strong>Picture & playback</strong> · From a phone screen to a home cinema</summary>

- ✓ [Windows HDR](docs/FEATURES.md#hdr-on-windows) with brightness presets for sunny rooms and optional SDR tone mapping.
- ✓ **Windows upscaling** with separate models for live action and animation on capable graphics cards. Press **U** to compare modes on the same scene.
- ✓ **Debanding** to smooth visible steps in skies and dark scenes.
- ✓ **Refresh rate matching** on supported Android TVs so the display follows the film.
- ✓ **Adaptive quality** that steps down when playback keeps stalling and back up when the connection recovers.
- ✓ Separate bitrate limits for home and internet streaming.
- ✓ Hardware acceleration, buffer size and low memory controls.
- ✓ A resizable floating player while you browse, plus picture-in-picture on supported devices.
- ✓ Optional background audio for videos when you lock your phone.

</details>

<details>
<summary><strong>Watching together, casting & controls</strong> · Friends, remotes and shortcuts</summary>

- ✓ [SyncPlay](docs/FEATURES.md#syncplay) with automatic drift correction and a saved timing offset for each device.
- ✓ [Chromecast, AirPlay and DLNA](docs/FEATURES.md#casting) with session reconnection and device discovery help.
- ✓ Choose whether other Jellyfin apps can control this device.
- ✓ [TV remote navigation](docs/FEATURES.md#on-a-television) with scrubbing that scales to the length of the video.
- ✓ Press Back twice to exit from the TV home screen, just in case you got a bit carried away.
- ✓ Custom keyboard shortcuts, Windows taskbar controls and media keys.
- ✓ Pause and use **comma** and **period** to step backwards and forwards through a scene.
- ✓ **Hold to speed up** on a phone or hold Space on desktop. You choose the speed.
- ✓ Double-tap to seek and slide along the edge of the screen to adjust volume.
- ✓ Skip intros and credits or start the next episode with the play button on your headphones.
- ✓ An optional **Still watching?** prompt after a run of episodes.
- ✓ **Sleep timer** with a “When this one ends” option for anyone who really does mean one more episode.

</details>

<details>
<summary><strong>Subtitles & languages</strong> · Find the right track and keep it in sync</summary>

- ✓ [Language rules](docs/FEATURES.md#languages) based on the original language, with exceptions for individual shows, collections and playlists.
- ✓ Search Jellyfin and optional Bazarr providers for subtitles matched to your release.
- ✓ [Detect subtitle drift](docs/FEATURES.md#subtitles) and correct speed and offset during playback without editing the server copy.
- ✓ **Time a line by ear** by entering a few words and tapping when you hear them.
- ✓ Fine-tune subtitle timing with a custom step size.
- ✓ Translate, clean up or sync subtitles to audio through Bazarr.
- ✓ Remove a bad subtitle file and optionally stop Bazarr fetching it again.

</details>

<details>
<summary><strong>Finding something to watch</strong> · Spoiler protection, requests and queues</summary>

- ✓ **Blur upcoming episodes** so a thumbnail doesn't give away who's still alive.
- ✓ Watch a trailer straight from a film or show's menu when one is available.
- ✓ Choose whether the heart means **this episode or the whole show**. Chudder remembers your answer for each series.
- ✓ Switch tabs without losing your place. Each tab remembers the pages you opened in it.
- ✓ Search through typos and put people with more credits in your library first.
- ✓ Filter by original language, available audio or subtitles.
- ✓ Explore studio pages or discover and request titles through Seerr.
- ✓ [Customise Continue watching and Next up](docs/FEATURES.md#continue-watching-and-next-up). Keep them separate or combine them and choose which unfinished episodes stay visible.
- ✓ **Hide a show until a new episode arrives** across all your devices. Bring it back sooner whenever you like.
- ✓ Choose posters or wide cards with optional silent previews from where you left off.
- ✓ Pick what fills the home banner, from favourites to a random selection, or hide it altogether.
- ✓ [Play a collection in release order](docs/FEATURES.md#queues-and-collections), starting with the first unseen film.
- ✓ Rearrange the queue with a remote or switch seasons without leaving the player.
- ✓ Shuffle a show or get an unwatched recommendation when you reach the end.
- ✓ Continue watching from the Android TV launcher while keeping locked accounts private.

</details>

<details>
<summary><strong>Personalisation & offline use</strong> · Make each device feel like yours</summary>

- ✓ [Named settings profiles](docs/FEATURES.md#settings-that-follow-you) with selective sync, change history, undo and file export or import.
- ✓ Fuzzy search across settings pages.
- ✓ Glass buttons by default, with Classic and Spotlight available alongside artwork colours, AMOLED black and background blur.
- ✓ Adjust poster sizes, pinch to zoom and hide individual backdrops.
- ✓ Pick a screensaver style and how long it waits before appearing.
- ✓ [Browse offline](docs/FEATURES.md#downloads) with local artwork, favourites and Continue watching.
- ✓ [Play your own video files](docs/FEATURES.md#local-files) straight from your device. Add a folder, check the matches and watch with your own subtitles.
- ✓ Update a downloaded show, album or playlist with just the new items and clear watched episodes.
- ✓ Choose download quality, Wi-Fi requirements, folder and simultaneous download limit.
- ✓ Set a size limit and retention period for cached images.

</details>

<details>
<summary><strong>Accounts & library management</strong> · From signing in to running your server</summary>

- ✓ Sign in with **Jellyfin Quick Connect** to spare yourself typing a password with a TV remote.
- ✓ Lock a profile and unlock it with biometrics on supported devices.
- ✓ **Incognito mode** stops Chudder reporting playback status to Jellyfin.
- ✓ Edit a show's metadata and artwork, including individual seasons and episodes, from one editor.
- ✓ See how far each library scan has progressed in the server control panel.
- ✓ Check when scheduled tasks run, start or stop them manually and refresh the Live TV guide.

Server management features require the appropriate Jellyfin permissions.
[More about accounts and server controls](docs/FEATURES.md#accounts-and-server-controls)

</details>

## What's new in 0.16.0

One change I'm particularly happy with is for subtitles that start out perfectly in sync and slowly
drift until someone answers a question nobody's asked yet.

Chudder can compare a subtitle file with a track inside the video.
Choose **Correct while playing** to adjust both speed and timing without
changing the file on your server. [See how subtitle correction works](docs/FEATURES.md#subtitles).

- **Android TV** now shows your Continue watching row on the launcher. Locked accounts stay private.
- **Windows HDR** can be switched off for a film if you'd prefer to watch it tone-mapped to SDR.
- **Library pages** update as films and episodes are added, changed or removed.
- **Remote control** can be turned off per device so other apps can't control playback there.

[0.16.0 release notes](https://github.com/JenteJan/Chudder/releases/tag/v0.16.0) ·
[All releases](https://github.com/JenteJan/Chudder/releases)

## Screenshots

Here's Chudder with **Glass** enabled. I used the Windows app at desktop,
tablet and phone sizes, plus TV mode, with a demo library of Blender Studio
open movies (CC BY) and public-domain classics.

**Desktop**

<p align="center">
  <img src="assets/marketing/screenshots/Desktop/dashboard.png" alt="Dashboard" width="32%">
  <img src="assets/marketing/screenshots/Desktop/show.png" alt="Sprite Fright in the desktop layout" width="32%">
  <img src="assets/marketing/screenshots/Desktop/film.png" alt="Charge in the desktop layout" width="32%">
</p>

<details>
<summary>More desktop views, tablet, phone and TV screenshots</summary>

<p align="center">
  <img src="assets/marketing/screenshots/Desktop/search.png" alt="Library search results and filters" width="32%">
  <img src="assets/marketing/screenshots/Desktop/library.png" alt="A library" width="32%">
  <img src="assets/marketing/screenshots/Desktop/settings.png" alt="Settings search" width="32%">
</p>

**Tablet**

<p align="center">
  <img src="assets/marketing/screenshots/Tablet/dashboard.png" alt="Dashboard on a tablet" width="32%">
  <img src="assets/marketing/screenshots/Tablet/show.png" alt="Sprite Fright in the tablet layout" width="32%">
  <img src="assets/marketing/screenshots/Tablet/film.png" alt="Charge in the tablet layout" width="32%">
</p>

**Phone**

<p align="center">
  <img src="assets/marketing/screenshots/Mobile/dashboard.png" alt="Dashboard on a phone" width="20%">
  <img src="assets/marketing/screenshots/Mobile/show.png" alt="Sprite Fright in the phone layout" width="20%">
  <img src="assets/marketing/screenshots/Mobile/film.png" alt="Charge in the phone layout" width="20%">
</p>

**Television**

The bright highlight shows where the remote's D-pad will act.

<p align="center">
  <img src="assets/marketing/screenshots/Television/dashboard.png" alt="Dashboard on a television" width="32%">
  <img src="assets/marketing/screenshots/Television/show.png" alt="Sprite Fright in the TV layout" width="32%">
  <img src="assets/marketing/screenshots/Television/film.png" alt="Charge in the TV layout" width="32%">
</p>

</details>

## Get started

You'll need access to a Jellyfin server. To look around first, open
[Chudder Web](https://jentejan.github.io/Chudder/), enter `https://demo.jellyfin.org/stable`
as the server and sign in as `demo` with the password blank.

[Download the latest release](https://github.com/JenteJan/Chudder/releases/latest)
or choose your platform for step-by-step instructions.

| Platform | What to download |
| --- | --- |
| [Windows](INSTALL.md#windows) | `Setup.exe` for a per-user install or the portable ZIP. The installer is unsigned, so SmartScreen may show a warning. |
| [macOS](INSTALL.md#macos) | The DMG |
| [Linux](INSTALL.md#linux) | AppImage, Flatpak bundle or ZIP |
| [Android and Android TV](INSTALL.md#android) | The APK for your device, usually `arm64-v8a`. [Add to Obtainium](https://apps.obtainium.imranr.dev/redirect?r=obtainium://add/https://github.com/JenteJan/Chudder) for updates. |
| [iPhone and iPad](INSTALL.md#iosipados) | The IPA for sideloading |
| [Web](INSTALL.md#web) | Use the hosted app or self-host with the Web ZIP or [Docker](INSTALL.md#docker). Check the web guide for servers on your local network. |

Windows and Android get the most hands-on testing from me. If something behaves
differently on your setup, I'd love to hear about it.

## Playback roadmap

See the [playback roadmap](docs/PLAYBACK_ROADMAP.md) for planned work on
direct play, HDR and smoother playback, including how we'll test each change.

## Found something I missed?

[Search existing issues](https://github.com/JenteJan/Chudder/issues) or
[open a new one](https://github.com/JenteJan/Chudder/issues/new/choose).
Tell me which device and Chudder version you're using, what you expected and
how I can reproduce it. Small annoyances are welcome here. That's how this
whole thing started.

[Pull requests](CONTRIBUTING.md) are welcome too. For a bigger change, open
an issue first so we can talk it through before you spend an evening on it.

## Support Chudder

I work on Chudder in my spare time. If it's become your everyday Jellyfin
client and you'd like to support the hours I put into it, you can
[sponsor me on GitHub](https://github.com/sponsors/JenteJan).

I'd also love to hear which little feature you'd miss most if you switched
clients. You already know mine. 🎧

## Thank you

Chudder is a fork of [Fladder](https://github.com/DonutWare/Fladder) by
[DonutWare](https://github.com/DonutWare) / [PartyDonut](https://github.com/PartyDonut).
I'm grateful for the architecture, the Jellyfin integration and so much of the
app I still use every day. I bring changes over selectively and aim to offer
fixes back when they'd help Fladder users too.

You can support the original project through [Fladder's sponsor links](https://github.com/DonutWare/Fladder).

<details>
<summary>Showcase credits</summary>

The showcase pairs recordings of Chudder's Glass interface with an original
soundtrack. The casting and SyncPlay scenes use matching footage to illustrate
playback across devices.

Edited film excerpts and artwork from [Charge](https://studio.blender.org/films/charge/),
[Sprite Fright](https://studio.blender.org/films/sprite-fright/) and
[Sintel](https://studio.blender.org/films/sintel/) are by Blender Studio and
the Blender Foundation, under Creative Commons Attribution (CC BY).

</details>

## License

Chudder is a modified version of Fladder, released under the
[GNU General Public License v3.0](LICENSE). The commit history records the changes.
