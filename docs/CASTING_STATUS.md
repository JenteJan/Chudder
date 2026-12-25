# Casting: what works where

A short overview of the coming version. [CASTING.md](CASTING.md) explains how it is built.

| From | Chromecast | DLNA | AirPlay video | Another Jellyfin app |
|---|---|---|---|---|
| Android | Yes | Yes | No | Yes |
| iOS | Yes | Yes | Yes | Yes |
| Windows, Linux | Yes | Yes | No | Yes |
| macOS | Yes | Yes | Yes | Yes |
| Web | Yes, Jellyfin's receiver only | No | No | Yes |

## What each path can do

| | Jellyfin's receiver | Google's receiver ("Cast with Google's player") | DLNA | AirPlay |
|---|---|---|---|---|
| Original file | The receiver decides | Yes, where the device plays it | Yes, where the device plays it | No |
| Only the sound converted | The receiver decides | Yes | Yes | Yes, where the device plays the picture |
| Text subtitles beside the film | The receiver decides | Yes, in the app's subtitle style | Yes, in the television's style | Yes, as part of the stream |
| Picture subtitles | Drawn into the picture | Drawn into the picture, by choice | Drawn into the picture, by choice | Drawn into the picture |
| Plays on with Chudder closed | Yes | Where it fetches the film from the server itself | Only where it fetches the file from the server itself | No |

The app's subtitle style is not sent from iOS yet.

## Known limits

- The format test shows what a device does with short clips. Whether you hear
  the sound is asked, not measured: no device reports it.
- A subtitle drawn into the picture means a conversion, and that loses HDR.
- AirPlay gets the film repacked by the server. The picture, HDR and surround
  sound stay as they are where the receiver takes them, and step down where it
  does not.
- With "Cast with Google's player", a Chromecast fetches the film from your server
  itself when it can reach it. When it cannot, for example over a VPN that only
  the phone is on, the film goes through Chudder, which then has to stay open.
- After a pause of more than five minutes the cast starts anew at the same
  place, because a television's screensaver can cover the film for good. That
  takes some seconds. Not from an iPhone or a browser yet.
- A Chromecast in a SyncPlay group follows the group loosely, not to the
  fraction of a second.
