# Roadmap

Planned work outside playback. Playback (picture, HDR, formats, sound and
casting) has its own [playback roadmap](PLAYBACK_ROADMAP.md).

## Controller support on Windows and Linux

Chudder already works with a TV remote and with an Android controller. On
Windows and Linux the app doesn't see a controller at all. A controller only
works there through a tool like Steam Input, which turns it into arrow keys
and Enter. That covers the basics, but it means:

- the on-screen keyboard can't open by itself when you pick up a controller;
- shoulder buttons, triggers and the menu button do nothing;
- without Steam running, a controller does nothing at all.

### Plan

1. **Read controllers directly.** XInput (and later GameInput) on Windows;
   SDL or evdev on Linux. All of them feed the same input layer that already
   handles TV remotes. So Home, the grids, the player and the on-screen
   keyboard work the same everywhere, with no new code per screen.
2. **Switch on controller input.** Pressing a controller button switches the
   app to controller mode: focus rings appear, and the on-screen keyboard opens
   in text fields. Moving the mouse or typing switches back.
3. **Use the extra buttons.** Shoulder buttons switch tabs or seasons;
   triggers seek in the player; Start opens the player menu; Back acts as Back.
   The mapping is shown in the settings and can be changed there.
4. **Play nicely with Steam Input.** Under Steam, Chudder ships a default
   controller layout, so Steam's own mapping doesn't fight Chudder's.

### Steam Deck and Steam Machine

SteamOS is Linux, so the Linux build is the target. Steps:

- a Flatpak that starts in full-screen TV layout when launched from Game Mode;
- the same controller layer as above;
- HDR and refresh-rate matching through the Linux video path;
- checks at 1280x800 (Deck) and on a 4K TV (Steam Machine).

### How we'll test it

- Widget tests drive the input layer with simulated controller events. The
  same D-pad walk tests that cover the TV cover these too.
- Hands-on checks with an Xbox controller on Windows (with and without Steam
  running) and on Linux.

### Later: game consoles

Controller support is the groundwork a console version would need, but a
console version is a much bigger step. It isn't planned yet:

- **Xbox** can run apps in Developer Mode. A store release needs the Xbox
  publishing program. Flutter has no Xbox target, so it would need its own
  engine port.
- **PlayStation and Nintendo Switch** need a publisher agreement and
  development kits. Their SDKs are under NDA, which is hard to square with
  Chudder's GPL licence. Flutter doesn't support either.
