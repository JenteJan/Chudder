import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/book_viewer_provider.dart';

void main() {
  test('a book\'s image pages are unpacked on an isolate, in archive order, and the archive is let go', () async {
    final directory = await Directory.systemTemp.createTemp('book_pages_test');
    addTearDown(() => directory.delete(recursive: true));

    final archive = Archive()
      ..addFile(ArchiveFile('001.jpg', 3, [1, 2, 3]))
      ..addFile(ArchiveFile('notes.txt', 2, [4, 5]))
      ..addFile(ArchiveFile('002.PNG', 1, [6]));
    final archiveFile = File('${directory.path}/archive.book')..writeAsBytesSync(ZipEncoder().encode(archive));

    final archivePath = archiveFile.path;
    final directoryPath = directory.path;
    final pages = await Isolate.run(() => extractBookPages(archivePath, directoryPath));

    expect(pages, ['$directoryPath/Pages/001.jpg', '$directoryPath/Pages/002.PNG']);
    expect(File(pages.first).readAsBytesSync(), [1, 2, 3]);
    expect(File(pages.last).readAsBytesSync(), [6]);
    // Closed, so the downloaded archive can be deleted afterwards (Windows
    // refuses to delete an open file).
    archiveFile.deleteSync();
  });

  test('the pages of books left open long ago go, and nothing else', () async {
    final temporary = await Directory.systemTemp.createTemp('book_pages_test');
    addTearDown(() => temporary.delete(recursive: true));
    final book = Directory('${temporary.path}/chudder-book-1234-0')..createSync();
    File('${book.path}/001.jpg').writeAsBytesSync([1, 2, 3]);
    final other = Directory('${temporary.path}/another-program')..createSync();

    await clearLeftBooks(temporary);
    expect(book.existsSync(), isTrue, reason: 'another copy of the app may have it open');

    await clearLeftBooks(temporary, now: DateTime.now().add(const Duration(days: 8)));
    expect(book.existsSync(), isFalse);
    expect(other.existsSync(), isTrue);
  });
}
