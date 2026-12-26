import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/items/channel_model.dart';
import 'package:chudder/models/items/channel_program.dart';
import 'package:chudder/models/playback/playback_model.dart';
import 'package:chudder/models/playback/tv_playback_model.dart';
import 'package:chudder/providers/video_player_provider.dart';
import 'package:chudder/screens/live_tv/live_tv_guide.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/video_player/tv_player_controls.dart';
import 'package:chudder/theme.dart';
import 'package:chudder/theme/button_look.dart';
import 'package:chudder/util/fladder_image.dart';
import 'package:chudder/util/focus_provider.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_button.dart';
import 'package:chudder/widgets/shared/safe_html.dart';

class VideoPlayerGuideWrapper extends StatefulWidget {
  final Widget child;
  const VideoPlayerGuideWrapper({
    required this.child,
    super.key,
  });

  @override
  State<VideoPlayerGuideWrapper> createState() => _VideoPlayerGuideWrapperState();
}

class _VideoPlayerGuideWrapperState extends State<VideoPlayerGuideWrapper> {
  bool guideVisible = false;
  final Duration animDuration = const Duration(milliseconds: 300);

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: animDuration,
      color: guideVisible ? Theme.of(context).colorScheme.surface : Colors.transparent,
      child: Stack(
        children: [
          Align(
            alignment: Alignment.topRight,
            child: AnimatedSwitcher(
              duration: animDuration,
              child: guideVisible
                  ? _GuideOverview(
                      closeGuide: () => setState(() {
                        guideVisible = false;
                      }),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
          // A card while the guide is open - the shrunk picture, a press goes
          // back to it - and out of the remote's reach while it is not: it
          // was a stop over the whole picture that did nothing. Excluded
          // rather than given no action, which would take the button out of
          // the tree and remount the picture inside it.
          ExcludeFocus(
            excluding: !guideVisible,
            child: FocusButton(
              ringOnHover: true,
              borderRadius: BorderRadius.circular(ButtonLookData.of(context).cardRadius),
              onTap: () {
                if (!guideVisible) return;
                setState(() {
                  guideVisible = false;
                });
              },
              child: Container(
                color: Colors.black,
                child: AnimatedFractionallySizedBox(
                  duration: animDuration,
                  widthFactor: guideVisible ? 0.5 : 1.0,
                  heightFactor: guideVisible ? 0.5 : 1.0,
                  alignment: Alignment.topLeft,
                  // Its own layer: the card's ring and hover over it do not
                  // repaint the picture.
                  child: RepaintBoundary(child: widget.child),
                ),
              ),
            ),
          ),
          if (!guideVisible)
            Visibility.maintain(
              visible: !guideVisible,
              child: ExcludeFocusTraversal(
                excluding: guideVisible,
                child: IgnorePointer(
                  ignoring: guideVisible,
                  child: TvPlayerControls(
                    showGuide: (value) {
                      setState(() {
                        guideVisible = value;
                      });
                    },
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _GuideOverview extends ConsumerStatefulWidget {
  final Function() closeGuide;
  const _GuideOverview({
    required this.closeGuide,
  });

  @override
  ConsumerState<_GuideOverview> createState() => _GuideOverviewState();
}

class _GuideOverviewState extends ConsumerState<_GuideOverview> {
  ChannelProgram? _selectedProgram;
  ChannelModel? _selectedChannel;

  @override
  void initState() {
    super.initState();
    final tvModel = ref.read(playBackModel);
    final tv = tvModel is TvPlaybackModel ? tvModel : null;

    _selectedProgram = tv?.currentProgram;
  }

  @override
  Widget build(BuildContext context) {
    final tvModel = ref.watch(playBackModel.select((value) => value is TvPlaybackModel ? value : null));

    final currentChanel = tvModel?.channel;
    final currentProgram = _selectedProgram ?? tvModel?.currentProgram;

    return LayoutBuilder(builder: (context, constraints) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Flexible(
            child: SizedBox(
              width: constraints.maxWidth * 0.5,
              child: Padding(
                padding: const EdgeInsets.all(12.0),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.start,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    SizedBox(
                      height: 125,
                      child: FladderImage(
                        image: currentChanel?.images?.primary,
                        fit: BoxFit.contain,
                      ),
                    ),
                    Text(
                      currentProgram?.name ?? "",
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    Text(currentProgram?.subLabel(context.localized) ?? ""),
                    const Divider(),
                    Expanded(
                      child: Row(
                        spacing: 12,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Flexible(
                            child: SizedBox(
                              width: 200,
                              child: AspectRatio(
                                aspectRatio: 0.75,
                                child: Container(
                                  decoration: BoxDecoration(
                                    borderRadius: FladderTheme.defaultPosterDecoration.borderRadius,
                                  ),
                                  foregroundDecoration: FladderTheme.defaultPosterDecoration,
                                  clipBehavior: Clip.hardEdge,
                                  child: FladderImage(
                                    image: currentProgram?.images?.primary,
                                    fit: BoxFit.fill,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Flexible(
                            child: OverviewText(
                              currentProgram?.overview ?? "",
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Row(
                      spacing: 8,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        // Closing is the second choice beside watching: a
                        // secondary of the look, not a second primary.
                        LookButton(
                          role: LookRole.secondary,
                          onTap: () {
                            setState(() {
                              _selectedProgram = null;
                            });
                            widget.closeGuide();
                          },
                          child: Text(context.localized.close),
                        ),
                        LookButton(
                          role: LookRole.primary,
                          onTap: () {
                            ref.read(playbackModelHelper).loadTVChannel(_selectedProgram?.channel);
                            widget.closeGuide();
                          },
                          child: Text(
                            _selectedProgram?.startDate.isAfter(DateTime.now()) ?? false
                                ? context.localized.watchChannel(_selectedChannel?.name ?? "")
                                : context.localized.watch,
                          ),
                        ),
                      ],
                    )
                  ],
                ),
              ),
            ),
          ),
          Flexible(
            child: LiveTvGuide(
              currentChannel: currentChanel,
              selectedProgram: tvModel?.currentProgram,
              onProgramSelected: (program, channel) async {
                if (_selectedProgram == program && currentChanel != channel) {
                  await showDefaultAlertDialog(
                    // A question, not a deletion: the main action, not the red one.
                    danger: false,
                    context,
                    context.localized.switchChannel,
                    context.localized.switchChannelDesc(program.name, channel.name),
                    (currentContext) async {
                      Navigator.of(currentContext).pop();
                      ref.read(playbackModelHelper).loadTVChannel(channel);
                      widget.closeGuide();
                    },
                    context.localized.watch,
                    (currentContext) async {
                      Navigator.of(currentContext).pop();
                    },
                    context.localized.decline,
                  );
                } else {
                  setState(() {
                    _selectedProgram = program;
                    _selectedChannel = channel;
                  });
                }
              },
              onLongPressProgram: (program, channel) {
                if (channel != currentChanel) {
                  showDefaultAlertDialog(
                    context,
                    context.localized.switchChannel,
                    context.localized.switchChannelDesc(program.name, channel.name),
                    (currentContext) async {
                      Navigator.of(currentContext).pop();
                      ref.read(playbackModelHelper).loadTVChannel(channel);
                      widget.closeGuide();
                    },
                    context.localized.watch,
                    (currentContext) async {
                      Navigator.of(currentContext).pop();
                    },
                    context.localized.decline,
                  );
                }
              },
              horizontalScrollController: ScrollController(),
            ),
          )
        ],
      );
    });
  }
}
