// dart tool/probe_mpv.dart <path to trusted libmpv>
// Query the packaged build without opening a file or creating a GPU context.
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

void main(List<String> args) {
  final lib = DynamicLibrary.open(File(args.single).absolute.path);
  final api = lib.lookupFunction<UnsignedLong Function(), int Function()>('mpv_client_api_version')();
  stdout.writeln('libmpv client API = ${api >> 16}.${api & 0xffff}');
  final create = lib.lookupFunction<Pointer<Void> Function(), Pointer<Void> Function()>('mpv_create');
  final init = lib.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('mpv_initialize');
  final option = lib
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>),
        int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>)
      >('mpv_set_option_string');
  final destroy = lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
    'mpv_terminate_destroy',
  );
  final release = lib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('mpv_free');
  final get = lib
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>)
      >('mpv_get_property_string');
  final player = create();
  if (player == nullptr) throw StateError('mpv_create failed');
  try {
    using((arena) {
      for (final name in ['config', 'load-scripts']) {
        if (option(player, name.toNativeUtf8(allocator: arena), 'no'.toNativeUtf8(allocator: arena)) < 0) {
          throw StateError('Cannot disable $name');
        }
      }
      final result = option(player, 'vo'.toNativeUtf8(allocator: arena), 'gpu-next'.toNativeUtf8(allocator: arena));
      stdout.writeln('vo=gpu-next option accepted = ${result >= 0}');
    });
    if (init(player) < 0) throw StateError('mpv_initialize failed');
    String? read(String key) => using((arena) {
      final value = get(player, key.toNativeUtf8(allocator: arena));
      if (value == nullptr) return null;
      try {
        return value.toDartString();
      } finally {
        release(value.cast());
      }
    });

    for (final key in ['mpv-version', 'libplacebo-version', 'ffmpeg-version', 'mpv-configuration']) {
      stdout.writeln('$key = ${read(key) ?? "unknown"}');
    }
    final properties = read('property-list')?.split(',');
    for (final key in ['frame-drop-count', 'decoder-frame-drop-count', 'display-fps', 'demuxer-cache-duration']) {
      stdout.writeln('$key registered = ${properties?.contains(key) ?? "unknown"}');
    }
  } finally {
    destroy(player);
  }
}
