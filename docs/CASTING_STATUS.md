# Casting: what works where

A short overview for 0.17. [CASTING.md](CASTING.md) explains how it is built.

| From | Chromecast | DLNA | AirPlay video | Another Jellyfin app |
|---|---|---|---|---|
| Android | Yes | Yes | No | Yes |
| iOS | Yes | Yes | Yes | Yes |
| Windows, Linux | Yes | Yes | No | Yes |
| macOS | Yes | Yes | Yes | Yes |
| Web | Yes, Jellyfin's receiver only | No | No | Yes |

## What each path can do

| | Jellyfin's receiver | Google's receiver ("Play original files") | DLNA | AirPlay |
|---|---|---|---|---|
| Original file | The receiver decides | Yes, where the device plays it | Yes, where the device plays it | No |
| Only the sound converted | The receiver decides | Yes | Yes | No |
| Text subtitles beside the film | The receiver decides | Yes, in the app's subtitle style | Yes, in the television's style | No, drawn into the picture |
| Picture subtitles | Drawn into the picture | Drawn into the picture, by choice | Drawn into the picture, by choice | Drawn into the picture |
| Plays on with Chudder closed | Yes | No | Only where it fetches the file from the server itself | No |

The app's subtitle style is not sent from iOS yet.

## Known limits

- The format test shows what a device does with short clips. Whether you hear
  the sound is asked, not measured: no device reports it.
- A subtitle drawn into the picture means a conversion, and that loses HDR.
- AirPlay always gets a conversion: H.264, stereo, at most 20 Mbps.
- A Chromecast in a SyncPlay group follows the group loosely, not to the
  fraction of a second.
