import 'dart:async';
import 'dart:developer';
import 'dart:io';

import 'package:audio_service_platform_interface/audio_service_platform_interface.dart';
import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';

import 'metadata.dart';
import 'mpris.dart';

class AudioServiceMpris extends AudioServicePlatform {
  late final DBusClient _dBusClient;
  late final OrgMprisMediaPlayer2 _mpris;
  AudioHandlerCallbacks? _handlerCallbacks;
  bool _isPlaying = false;

  void _listenToOpenUriStream() {
    _mpris.openUriStream.listen((uri) {
      if (_handlerCallbacks == null) return;

      _handlerCallbacks!.playFromUri(PlayFromUriRequest(uri: uri));
    });
  }

  void _listenToSeekStream() {
    _mpris.positionStream.listen((position) {
      if (_handlerCallbacks == null) return;

      _handlerCallbacks!.seek(SeekRequest(position: position));
    });
  }

  void _listenToControlStream() {
    _mpris.controlStream.listen((event) {
      log('Requested from DBus: $event', name: 'audio_service_mpris');
      if (_handlerCallbacks == null) return;

      switch (event) {
        case 'play':
          _handlerCallbacks!.play(const PlayRequest());
        case 'pause':
          _handlerCallbacks!.pause(const PauseRequest());
        case 'next':
          _handlerCallbacks!.skipToNext(const SkipToNextRequest());
        case 'previous':
          _handlerCallbacks!.skipToPrevious(const SkipToPreviousRequest());
        case 'stop':
          _handlerCallbacks!.stop(const StopRequest());
        case 'playPause':
          _isPlaying
              ? _handlerCallbacks!.pause(const PauseRequest())
              : _handlerCallbacks!.play(const PlayRequest());
      }
    });
  }

  /// Chudder answers 'dbusVolume' with the volume as it is after it, and
  /// without a value with the volume as it is.
  Future<void> _askVolume([double? value]) async {
    final callbacks = _handlerCallbacks;
    if (callbacks == null) return;
    final volume = await callbacks.customAction(
        CustomActionRequest(name: 'dbusVolume', extras: value == null ? null : {'value': value}));
    if (volume is double) _mpris.volume = volume;
  }

  void _listenToVolumeStream() {
    _mpris.volumeStream.listen((value) {
      unawaited(_askVolume(value));
    });
  }

  /// Passes on what is asked of [mpris], apart from the bus it is on.
  @visibleForTesting
  void attach(OrgMprisMediaPlayer2 mpris) {
    _mpris = mpris..onReadVolume = _askVolume;
    _listenToControlStream();
    _listenToSeekStream();
    _listenToOpenUriStream();
    _listenToVolumeStream();
  }

  static void registerWith() {
    AudioServicePlatform.instance = AudioServiceMpris();
  }

  @override
  Future<void> configure(ConfigureRequest request) async {
    log('Configure AudioServiceLinux.', name: 'audio_service_mpris');
    assert(
        request.config.androidNotificationChannelId != null,
        "androidNotificationChannelId is required for registering"
        " DBus object. e.g com.ryanheise.myapp.channel.audio");

    _dBusClient = DBusClient.session();
    attach(OrgMprisMediaPlayer2(
        path: DBusObjectPath('/org/mpris/MediaPlayer2'),
        identity: request.config.androidNotificationChannelName));

    await _dBusClient.registerObject(_mpris);
    await _dBusClient.requestName(
        'org.mpris.MediaPlayer2.${request.config.androidNotificationChannelId}.instance$pid',
        flags: {DBusRequestNameFlag.doNotQueue});
  }

  @override
  Future<void> setState(SetStateRequest request) async {
    final state = request.state;
    _isPlaying = state.playing;
    _mpris.setPosition(state.updatePosition,
        at: state.updateTime, speed: _isPlaying ? state.speed : 0);
    final offered = {...state.controls.map((control) => control.action), ...state.systemActions};
    _mpris.canGoNext = offered.contains(MediaActionMessage.skipToNext);
    _mpris.canGoPrevious = offered.contains(MediaActionMessage.skipToPrevious);
    _mpris.playbackState = _isPlaying ? 'Playing' : 'Paused';
  }

  @override
  Future<void> setQueue(SetQueueRequest request) async {
    log('setQueue() has not been implemented.', name: 'audio_service_mpris');
  }

  @override
  Future<void> setMediaItem(SetMediaItemRequest request) async {
    List<String>? artist;
    if (request.mediaItem.artist != null) artist = [request.mediaItem.artist!];

    List<String>? genre;
    if (request.mediaItem.genre != null) genre = [request.mediaItem.genre!];

    _mpris.metadata = Metadata(
        title: request.mediaItem.title,
        length: request.mediaItem.duration,
        artist: artist,
        artUrl: request.mediaItem.artUri.toString(),
        album: request.mediaItem.album,
        genre: genre);
  }

  @override
  Future<void> stopService(StopServiceRequest request) async {
    _mpris.playbackState = 'Stopped';
  }

  @override
  Future<void> notifyChildrenChanged(NotifyChildrenChangedRequest request) async {
    throw UnimplementedError('notifyChildrenChanged() has not been implemented.');
  }

  @override
  void setHandlerCallbacks(AudioHandlerCallbacks callbacks) {
    _handlerCallbacks = callbacks;
  }
}
