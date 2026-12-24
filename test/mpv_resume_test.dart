import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/wrappers/players/mpv_resume.dart';

void main() {
  late List<String> did;
  late Duration? at;
  late MpvResume resume;
  Future<void> Function()? whileAsking;
  Future<void> Function()? whileSetting;
  const place = Duration(seconds: 100);

  setUp(() {
    did = [];
    at = null;
    whileAsking = null;
    whileSetting = null;
    resume = MpvResume(
      setProperty: (name, value) async {
        did.add('$name=$value');
        await whileSetting?.call();
      },
      position: () async {
        await whileAsking?.call();
        return at;
      },
      seek: (target) async => did.add('seek ${target.inSeconds}'),
    );
  });

  test('a keyframe within reach is where the film goes on, and seeks are exact again', () async {
    await resume.begin(place, near: true);
    expect(did, ['hr-seek=no']);
    // 250 frames at 23.976 a second.
    at = const Duration(milliseconds: 100000 - 10427);
    await resume.started();
    expect(did, ['hr-seek=no', 'hr-seek=yes']);
  });

  test('a keyframe too far back is left for the exact place, with an exact seek', () async {
    await resume.begin(place, near: true);
    at = const Duration(milliseconds: 88900);
    await resume.started();
    expect(did, ['hr-seek=no', 'hr-seek=yes', 'seek 100']);
  });

  test('a start mpv did not take is put right too', () async {
    await resume.begin(place, near: true);
    at = Duration.zero;
    await resume.started();
    expect(did.last, 'seek 100');
  });

  test('exact starts and starts at the beginning touch nothing', () async {
    await resume.begin(place, near: false);
    await resume.begin(Duration.zero, near: true);
    at = Duration.zero;
    await resume.started();
    expect(did, isEmpty);
  });

  test('a seek before the film started is exact and stands', () async {
    await resume.begin(place, near: true);
    await resume.cancel();
    at = Duration.zero;
    await resume.started();
    expect(did, ['hr-seek=no', 'hr-seek=yes']);
  });

  test('a seek or another file while the place is being checked stands', () async {
    await resume.begin(place, near: true);
    at = Duration.zero;
    whileAsking = resume.cancel;
    await resume.started();
    expect(did, isNot(contains('seek 100')));
  });

  test('a seek while seeks are being made exact again stands', () async {
    await resume.begin(place, near: true);
    at = const Duration(seconds: 13);
    whileSetting = resume.cancel;
    await resume.started();
    expect(did, isNot(contains('seek 100')));
  });

  test('a file that never started does not leave the next one on keyframes', () async {
    await resume.begin(place, near: true);
    await resume.begin(place, near: false);
    expect(did, ['hr-seek=no', 'hr-seek=yes']);
  });
}
