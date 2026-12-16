import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/util/gpu_memory.dart';

GpuMemory reading(int localMb, {int budgetMb = 7000, int nonLocalMb = 10, bool game = false, int priority = 2}) =>
    GpuMemory(
      priority: priority,
      localUsage: localMb << 20,
      localBudget: budgetMb << 20,
      nonLocalUsage: nonLocalMb << 20,
      nonLocalBudget: 16000 << 20,
      gameInFront: game,
    );

void main() {
  late DateTime now;
  late GpuMemoryLog log;

  setUp(() {
    now = DateTime(2026, 12, 16, 12);
    log = GpuMemoryLog(clock: () => now);
  });

  String? at(Duration later, GpuMemory memory) {
    now = now.add(later);
    return log.lineFor(memory);
  }

  test('the first reading is logged, a steady one is not until the hour is up', () {
    expect(
      log.lineFor(reading(219)),
      'GPU memory 219 MB of 7000 MB budget, 10 MB in system RAM; GPU scheduling class 2',
    );
    for (var i = 0; i < 719; i++) {
      expect(at(const Duration(seconds: 5), reading(219, nonLocalMb: 10 - i % 3)), isNull);
    }
    // The 720th reading of five seconds: the hour is up.
    expect(at(const Duration(seconds: 5), reading(219)), isNotNull);
    expect(at(const Duration(seconds: 5), reading(219)), isNull);
  });

  test('a real move is logged, jitter is not', () {
    log.lineFor(reading(219));
    expect(at(const Duration(seconds: 5), reading(240)), isNull, reason: 'under 32 MB');
    expect(at(const Duration(seconds: 5), reading(363)), contains('363 MB'));
    expect(at(const Duration(seconds: 5), reading(219)), contains('219 MB'));
  });

  test('at two gigabytes a move must also be a tenth', () {
    log.lineFor(reading(2000));
    expect(at(const Duration(seconds: 5), reading(2100)), isNull);
    expect(at(const Duration(seconds: 5), reading(2250)), isNotNull);
  });

  test('system RAM spill moving counts too', () {
    log.lineFor(reading(219, nonLocalMb: 7));
    expect(at(const Duration(seconds: 5), reading(219, nonLocalMb: 90)), contains('90 MB in system RAM'));
  });

  test('crossing the budget is logged at once, each way', () {
    log.lineFor(reading(1000, budgetMb: 1010));
    expect(at(const Duration(seconds: 5), reading(1020, budgetMb: 1010)), startsWith('Over the GPU budget: '));
    expect(at(const Duration(seconds: 5), reading(1021, budgetMb: 1010)), isNull);
    expect(at(const Duration(seconds: 5), reading(1000, budgetMb: 1010)), startsWith('Back under the GPU budget: '));
  });

  test('a game coming to the front or leaving is logged', () {
    log.lineFor(reading(300));
    expect(at(const Duration(seconds: 5), reading(300, game: true)), endsWith('full-screen program in front'));
    expect(at(const Duration(seconds: 5), reading(300, game: true)), isNull);
    expect(at(const Duration(seconds: 5), reading(300, priority: 1)), isNotNull);
  });
}
