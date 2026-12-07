// Which audio filters the libmpv carries, found by playing a tone through
// each (see probeMpvAudioFilters). The web has no libmpv.
export 'package:chudder/wrappers/players/mpv_filter_probe_native.dart'
    if (dart.library.html) 'package:chudder/stubs/web/mpv_filter_probe_web.dart'
    show probeMpvAudioFilters;
