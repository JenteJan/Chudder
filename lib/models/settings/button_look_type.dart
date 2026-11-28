/// How every button in the app looks, picked in the client settings. One set
/// of rules drawn three ways - see chudder-lab/button-system.
///
/// - [classic]: today's Material look made consistent - tonal fills beside the
///   one main action, 12 px corners, a soft wash on hover, a ring for the remote.
/// - [glass]: frosted, see-through capsules that let the picture and the
///   artwork through; selected things go solid white, focus glows and grows.
/// - [spotlight]: controls stay quiet and dimmed until one is landed on, which
///   lights up white and grows, the way television home screens work.
enum ButtonLook { classic, glass, spotlight }
