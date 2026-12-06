import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// How much physical memory the machine has, and how much of it is free for
/// the taking - not what this app uses, but what is left for anyone.
class SystemMemory {
  const SystemMemory({required this.totalBytes, required this.availableBytes});

  final int totalBytes;
  final int availableBytes;

  double get availableShare => totalBytes <= 0 ? 1 : availableBytes / totalBytes;

  /// Whether [read] can tell on this platform. Windows asks the system; Linux
  /// and Android read /proc/meminfo. Elsewhere only the system's own warning
  /// (didHaveMemoryPressure) is there to go by.
  static bool get supported => (Platform.isWindows || Platform.isLinux || Platform.isAndroid);

  /// How much memory the machine has in all, or null where it cannot be
  /// read: everywhere [read] works, and on a Mac, an iPhone and an iPad,
  /// which say their total but not what is free. What is sized by the
  /// machine (mpv's read-ahead, the image cache) took the largest size there,
  /// 150 MB of film ahead on a 3 GB iPad.
  static int? machineTotal() {
    if (Platform.isMacOS || Platform.isIOS) {
      try {
        return _appleTotal();
      } catch (_) {
        return null;
      }
    }
    return read()?.totalBytes;
  }

  static int? _appleTotal() {
    final name = 'hw.memsize'.toNativeUtf8();
    final value = calloc<Uint64>();
    final size = calloc<Size>()..value = sizeOf<Uint64>();
    try {
      final status = _sysctlbyname(name, value.cast(), size, nullptr, 0);
      if (status != 0 || value.value <= 0) return null;
      return value.value;
    } finally {
      calloc.free(name);
      calloc.free(value);
      calloc.free(size);
    }
  }

  static final _sysctlbyname = DynamicLibrary.process().lookupFunction<
      Int32 Function(Pointer<Utf8>, Pointer<Void>, Pointer<Size>, Pointer<Void>, Size),
      int Function(Pointer<Utf8>, Pointer<Void>, Pointer<Size>, Pointer<Void>, int)>('sysctlbyname');

  /// The machine's memory now, or null where it cannot be read.
  static SystemMemory? read() {
    if (!supported) return null;
    try {
      return Platform.isWindows ? _windows() : _procMeminfo();
    } catch (_) {
      return null;
    }
  }

  static SystemMemory? _procMeminfo() {
    int? field(List<String> lines, String name) {
      final line = lines.where((line) => line.startsWith('$name:')).firstOrNull;
      final kb = int.tryParse(line?.split(RegExp(r'\s+'))[1] ?? '');
      return kb == null ? null : kb * 1024;
    }

    final lines = File('/proc/meminfo').readAsLinesSync();
    final total = field(lines, 'MemTotal');
    final available = field(lines, 'MemAvailable');
    if (total == null || available == null) return null;
    return SystemMemory(totalBytes: total, availableBytes: available);
  }

  static SystemMemory? _windows() {
    final status = calloc<_MemoryStatusEx>();
    try {
      status.ref.length = sizeOf<_MemoryStatusEx>();
      if (_globalMemoryStatusEx(status) == 0) return null;
      return SystemMemory(totalBytes: status.ref.totalPhys, availableBytes: status.ref.availPhys);
    } finally {
      calloc.free(status);
    }
  }

  static final _globalMemoryStatusEx = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<Int32 Function(Pointer<_MemoryStatusEx>), int Function(Pointer<_MemoryStatusEx>)>(
        'GlobalMemoryStatusEx',
      );
}

/// MEMORYSTATUSEX.
final class _MemoryStatusEx extends Struct {
  @Uint32()
  external int length;
  @Uint32()
  external int memoryLoad;
  @Uint64()
  external int totalPhys;
  @Uint64()
  external int availPhys;
  @Uint64()
  external int totalPageFile;
  @Uint64()
  external int availPageFile;
  @Uint64()
  external int totalVirtual;
  @Uint64()
  external int availVirtual;
  @Uint64()
  external int availExtendedVirtual;
}
