// Labels on a device and on the server: a tap waits for nobody, two devices
// at once lose nothing, and an answer that is empty, late or damaged takes
// nothing away.

import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/labels/label_book.dart';
import 'package:chudder/models/labels/media_label.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/labels/labels_provider.dart';
import 'package:chudder/providers/labels/labels_storage.dart';
import 'package:chudder/providers/user_provider.dart';

/// The server's record: written whole, as Jellyfin does.
class _Server {
  Map<String, Object?> stored = {'chromecastVersion': 'stable'};
  int reads = 0;
  int writes = 0;
  bool down = false;
  Duration slow = const Duration(milliseconds: 40);
}

class _Remote implements LabelsRemote {
  _Remote(this.server);
  final _Server server;

  @override
  Future<Map<String, Object?>?> read() async {
    server.reads++;
    await Future<void>.delayed(server.slow);
    if (server.down) return null;
    final answer = Map.of(server.stored);
    await Future<void>.delayed(server.slow);
    return answer;
  }

  @override
  Future<bool> write(Map<String, String> stored) async {
    await Future<void>.delayed(server.slow);
    if (server.down) return false;
    server.writes++;
    server.stored = Map.of(stored);
    await Future<void>.delayed(server.slow);
    return true;
  }
}

class _Storage implements LabelsStorage {
  final Map<String, Map<String, Object?>> files = {};
  Duration slow = const Duration(milliseconds: 10);
  int writes = 0;
  bool failing = false;

  @override
  Future<Map<String, Object?>?> read(String owner) async {
    await Future<void>.delayed(slow);
    if (failing) throw Exception('in use');
    return files[owner];
  }

  @override
  Future<void> write(String owner, Map<String, String> stored) async {
    await Future<void>.delayed(slow);
    writes++;
    files[owner] = Map.of(stored);
  }

  @override
  Future<void> delete(String owner) async => files.remove(owner);

  @override
  Future<void> setAside(String owner) async => files['$owner.damaged'] = files.remove(owner)!;
}

AccountModel _account(String id) => AccountModel(
  name: id,
  id: id,
  avatar: '',
  lastUsed: DateTime(2026),
  credentials: CredentialsModel(serverId: 'server'),
);

class _User extends User {
  @override
  AccountModel? build() => _account('me');

  void sign(String id) => state = _account(id);
}

class _Online extends ConnectivityStatus {
  @override
  ConnectionState build() => ConnectionState.wifi;
}

class _Device {
  _Device(_Server server, {_Storage? storage}) : storage = storage ?? _Storage() {
    container = ProviderContainer(
      overrides: [
        userProvider.overrideWith(_User.new),
        connectivityStatusProvider.overrideWith(_Online.new),
        labelsRemoteProvider.overrideWithValue(_Remote(server)),
        labelsStorageProvider.overrideWithValue(this.storage),
      ],
    );
    container.listen(labelsProvider, (_, _) {});
  }

  final _Storage storage;
  late final ProviderContainer container;

  LabelsNotifier get labels => container.read(labelsProvider.notifier);
  LabelBook get book => container.read(labelsProvider);
  List<String> inside(String label) => book.contents(label).map((entry) => entry.key).toList();
  void put(String item, {String label = kWatchLaterId, bool inside = true}) =>
      labels.setItems(label, [item], inside: inside);
}

void _run(void Function(FakeAsync time) body) => fakeAsync(body, initialTime: DateTime.utc(2026, 12, 27, 20));

void main() {
  test('a tap is there at once, then on the device, then on the server', () {
    _run((time) {
      final server = _Server();
      final phone = _Device(server);
      phone.put('film');
      expect(phone.inside(kWatchLaterId), ['film'], reason: 'before anything was even read');
      time.elapse(const Duration(milliseconds: 100));
      expect(LabelBook.decode(phone.storage.files.values.single).contains(kWatchLaterId, 'film'), isTrue);
      expect(server.writes, 0);
      time.elapse(const Duration(seconds: 4));
      expect(LabelBook.decode(server.stored).contains(kWatchLaterId, 'film'), isTrue);
      expect(server.stored['chromecastVersion'], 'stable', reason: 'what is not ours stays');
      expect(phone.labels.waiting, isFalse);
    });
  });

  test('a run of taps is one write', () {
    _run((time) {
      final server = _Server();
      final phone = _Device(server);
      for (var i = 0; i < 20; i++) {
        phone.put('film$i');
        time.elapse(const Duration(milliseconds: 200));
      }
      time.elapse(const Duration(seconds: 5));
      expect(server.writes, 1);
      expect(server.reads, 2, reason: 'once before, once to see that it is still there');
    });
  });

  test('nothing new is nothing written', () {
    _run((time) {
      final server = _Server();
      final phone = _Device(server)..put('film');
      time.elapse(const Duration(seconds: 5));
      final writes = server.writes, kept = phone.storage.writes, book = phone.book;
      for (var i = 0; i < 5; i++) {
        phone.labels.sync();
        time.elapse(const Duration(seconds: 1));
      }
      expect(server.writes, writes);
      expect(phone.storage.writes, kept);
      expect(identical(phone.book, book), isTrue, reason: 'nobody on screen is told of anything');
    });
  });

  test('four devices at once, a hundred times: every change is kept, on all of them', () {
    _run((time) {
      final server = _Server();
      final devices = [for (var i = 0; i < 4; i++) _Device(server)];
      for (var round = 0; round < 100; round++) {
        for (final (i, device) in devices.indexed) {
          device.put('r$round-d$i');
        }
        time.elapse(const Duration(seconds: 3));
      }
      time.elapse(const Duration(minutes: 11));
      for (final device in devices) {
        device.labels.sync();
      }
      time.elapse(const Duration(minutes: 1));
      expect(LabelBook.decode(server.stored).contents(kWatchLaterId), hasLength(400));
      for (final device in devices) {
        expect(device.inside(kWatchLaterId), hasLength(400));
      }
    });
  });

  test('without a server everything works, and goes there when it is back', () {
    _run((time) {
      final server = _Server()..down = true;
      final phone = _Device(server)..put('a');
      time.elapse(const Duration(minutes: 30));
      phone.put('b');
      expect(phone.inside(kWatchLaterId), ['b', 'a']);
      final asked = server.reads;
      time.elapse(const Duration(hours: 1));
      expect(server.reads - asked, lessThan(10), reason: 'it does not keep knocking');
      server.down = false;
      time.elapse(const Duration(minutes: 11));
      expect(LabelBook.decode(server.stored).contents(kWatchLaterId), hasLength(2));
    });
  });

  test('a record that is damaged or of a later version is not written over', () {
    for (final stored in [
      {'labels.v': '1', 'labels.list': '{"a"'},
      {'labels.v': '7', 'labels.list': '{}'},
    ]) {
      _run((time) {
        final server = _Server()..stored = stored;
        final phone = _Device(server)..put('film');
        time.elapse(const Duration(minutes: 30));
        expect(server.writes, 0);
        expect(phone.inside(kWatchLaterId), ['film']);
        expect(phone.storage.files, isNotEmpty, reason: 'it is still kept here');
      });
    }
  });

  test('this device keeps a copy of a later version as it is', () {
    _run((time) {
      final storage = _Storage();
      final later = {'labels.v': '7', 'labels.list': '{}'};
      storage.files['server.me'] = later;
      final server = _Server();
      _Device(server, storage: storage).put('film');
      time.elapse(const Duration(minutes: 1));
      expect(storage.files['server.me'], later);
      expect(server.writes, 0);
    });
  });

  test('another account signing in halfway gets nothing of the first', () {
    _run((time) {
      final server = _Server();
      final phone = _Device(server)..put('mine');
      time.elapse(const Duration(milliseconds: 2050));
      expect(server.reads, 1, reason: 'the first account is being read');
      (phone.container.read(userProvider.notifier) as _User).sign('you');
      expect(phone.book.contents(kWatchLaterId), isEmpty);
      time.elapse(const Duration(minutes: 1));
      expect(phone.book.contents(kWatchLaterId), isEmpty);
      expect(server.writes, 0);
      expect(phone.storage.files.keys, ['server.me']);
      (phone.container.read(userProvider.notifier) as _User).sign('me');
      phone.container.read(labelsProvider);
      time.elapse(const Duration(seconds: 1));
      expect(phone.inside(kWatchLaterId), ['mine']);
    });
  });

  test('signing out takes the copy along once the server has everything', () {
    _run((time) {
      final server = _Server();
      final phone = _Device(server)..put('film');
      phone.labels.forget(_account('me'));
      time.elapse(const Duration(seconds: 5));
      expect(LabelBook.decode(server.stored).contents(kWatchLaterId), hasLength(1));
      expect(phone.storage.files, isEmpty);

      server.down = true;
      phone.put('unsent');
      phone.labels.forget(_account('me'));
      time.elapse(const Duration(seconds: 5));
      expect(phone.storage.files, isNotEmpty, reason: 'nowhere else yet');
    });
  });

  test('undoing puts back what was there', () {
    _run((time) {
      final phone = _Device(_Server())..put('a');
      time.elapse(const Duration(seconds: 1));
      final undo = phone.labels.setItems(kWatchLaterId, ['a', 'b'], inside: false);
      expect(phone.inside(kWatchLaterId), isEmpty);
      undo();
      expect(phone.inside(kWatchLaterId), ['a']);
    });
  });

  test('on disk: read back as written, and a broken file starts over', () async {
    final folder = await Directory.systemTemp.createTemp('labels_');
    addTearDown(() => folder.delete(recursive: true));
    final storage = LabelsFileStorage(Future.value(folder));
    expect(await storage.read('server.me'), isNull);
    final book = LabelBook.empty.withMarks('later', {for (var i = 0; i < 3000; i++) 'film$i': 1}, DateTime(2026));
    await storage.write('server.me', book.encode());
    expect(LabelBook.decode((await storage.read('server.me'))!).contents('later'), hasLength(3000));
    expect(folder.listSync(), hasLength(1), reason: 'no half files left behind');
    File('${folder.path}/server.me.json').writeAsStringSync(jsonEncode(book.encode()).substring(0, 500));
    await expectLater(storage.read('server.me'), throwsFormatException);
    await storage.delete('server.me');
    expect(folder.listSync(), isEmpty);
  });

  test('labels past putting back on the server do not keep it writing', () {
    _run((time) {
      final server = _Server();
      final tablet = _Device(server);
      final old = tablet.labels.create('Old');
      tablet.put('a', label: old);
      time.elapse(const Duration(seconds: 1));
      tablet.labels.delete(old);
      time.elapse(const Duration(seconds: 10));
      time.elapse(const Duration(days: 40));

      final phone = _Device(server)..put('film');
      final writes = server.writes;
      time.elapse(const Duration(hours: 1));
      expect(server.writes - writes, 1);
      expect(phone.labels.waiting, isFalse);
      expect(LabelBook.decode(server.stored).marks.keys, [kWatchLaterId]);
    });
  });

  test('another account taken off this device: gone when the server has it all, kept when not', () {
    for (final down in [false, true]) {
      _run((time) {
        final server = _Server()..down = down;
        final phone = _Device(server)..put('film');
        time.elapse(const Duration(seconds: 10));
        (phone.container.read(userProvider.notifier) as _User).sign('you');
        time.elapse(const Duration(seconds: 1));
        phone.labels.forget(_account('me'));
        time.elapse(const Duration(seconds: 10));
        expect(phone.storage.files.containsKey('server.me'), down);
      });
    }
  });

  test('a copy that cannot be read is not written over, a damaged one is put aside', () {
    _run((time) {
      final storage = _Storage()..failing = true;
      storage.files['server.me'] = {'labels.v': '1', 'kept': 'yes'};
      final phone = _Device(_Server(), storage: storage)..put('film');
      time.elapse(const Duration(minutes: 1));
      expect(storage.files['server.me']!['kept'], 'yes');
      expect(phone.inside(kWatchLaterId), ['film']);
      expect(phone.labels.waiting, isFalse, reason: 'the server has it');
    });
    _run((time) {
      final storage = _Storage();
      storage.files['server.me'] = {'labels.v': '1', 'labels.list': '{"a"'};
      _Device(_Server(), storage: storage).put('film');
      time.elapse(const Duration(minutes: 1));
      expect(storage.files['server.me.damaged']!['labels.list'], '{"a"');
      expect(LabelBook.decode(storage.files['server.me']!).contains(kWatchLaterId, 'film'), isTrue);
    });
  });
}
