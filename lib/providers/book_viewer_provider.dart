import 'dart:async';
import 'dart:developer';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/widgets.dart';

import 'package:archive/archive_io.dart';
import 'package:chopper/chopper.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/book_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/providers/connectivity_provider.dart';
import 'package:chudder/providers/service_provider.dart';
import 'package:chudder/providers/user_provider.dart';

class BookViewerModel {
  final BookModel? book;
  final bool loading;
  final List<String> pages;
  final int currentPage;
  BookViewerModel({
    this.book,
    this.loading = false,
    this.pages = const [],
    this.currentPage = 0,
  });

  int get clampedCurrentPage => currentPage.clamp(0, pages.length);

  BookViewerModel copyWith({
    ValueGetter<BookModel?>? book,
    bool? loading,
    List<String>? pages,
    int? currentPage,
  }) {
    return BookViewerModel(
      book: book != null ? book.call() : this.book,
      loading: loading ?? this.loading,
      pages: pages ?? this.pages,
      currentPage: currentPage ?? this.currentPage,
    );
  }
}

/// Writes the pages (the image files) of the book archive at [archivePath] to
/// `Pages/` under [directory], and returns their paths in archive order.
List<String> extractBookPages(String archivePath, String directory) {
  final inputStream = InputFileStream(archivePath);
  try {
    final archive = ZipDecoder().decodeStream(inputStream);
    final List<String> imagesPath = [];
    for (var file in archive.files) {
      //filter out files with image extension
      if (file.isFile && _isImageFile(file.name)) {
        final path = '$directory/Pages/${file.name}';
        final outputStream = OutputFileStream(path);
        file.writeContent(outputStream);
        imagesPath.add(path);
        outputStream.close();
      }
    }
    return imagesPath;
  } finally {
    inputStream.closeSync();
  }
}

//Simple file checker
bool _isImageFile(String filePath) {
  final imageExtensions = ['jpg', 'jpeg', 'png', 'gif', 'bmp', 'tiff', 'tif', 'webp'];
  final fileExtension = filePath.toLowerCase().split('.').last;
  return imageExtensions.contains(fileExtension);
}

/// A book's page as the reader draws it, kept in the app's own picture cache
/// and so within its limit. Under a cache name each page got a cache to
/// itself, which nothing ever emptied: a volume read to the end was a
/// gigabyte or more. Flutter's own provider: the one of extended_image does
/// not compile for the web.
ImageProvider bookPageImage(String path) => FileImage(File(path));

/// [extractBookPages] on an isolate of its own. Apart from its caller: a
/// closure made there takes what the caller's other closures hold along, and
/// a provider cannot be sent to an isolate.
Future<List<String>> _extractOnIsolate(String archivePath, String directory) =>
    Isolate.run(() => extractBookPages(archivePath, directory));

/// Whether [error] is the line dropping, rather than the disk or the server
/// refusing.
bool _isDroppedLine(Object error) =>
    error is http.ClientException || error is SocketException || error is HttpException;

/// The book was closed, or another one opened, before it was all here.
class BookClosedException implements Exception {
  const BookClosedException();
}

/// Asks for the archive of the book [itemId] as it comes in, through the same
/// client as every other request: its address, login and retries. The
/// generated call collects the whole archive in memory and makes a text of
/// it as well.
Future<Response<Stream<List<int>>>> requestBookArchive(ChopperClient client, String itemId) =>
    client.send<Stream<List<int>>, List<int>>(
      Request('GET', Uri.parse('/Items/$itemId/Download'), client.baseUrl),
      responseConverter: (response) => response as Response<Stream<List<int>>>,
    );

/// What the folder of an open book's pages starts with, in the system's
/// temporary folder.
const _bookFolder = 'chudder-book-';

/// Deletes the pages in [temporary] of books that were open when the app
/// ended, hundreds of megabytes for a comic: Windows keeps its temporary
/// folder as it is. Not those of the last week, which another copy of the app
/// may have open.
Future<void> clearLeftBooks(Directory temporary, {DateTime? now}) async {
  final before = (now ?? DateTime.now()).subtract(const Duration(days: 7));
  try {
    await for (final entry in temporary.list(followLinks: false)) {
      if (entry is! Directory || !p.basename(entry.path).startsWith(_bookFolder)) continue;
      try {
        if ((await entry.stat()).modified.isBefore(before)) await entry.delete(recursive: true);
      } catch (_) {
        // In use, or somebody else's.
      }
    }
  } catch (e) {
    log('The pages of old books were not cleared: $e');
  }
}

/// Writes the archive [request] answers with to [file], piece by piece, and
/// stops once [closed] completes. A line that drops halfway starts the
/// download over, [attempts] times in all. Whatever goes wrong, no half
/// archive is left at [file].
Future<void> writeBookArchive({
  required Future<Response<Stream<List<int>>>> Function() request,
  required File file,
  required Future<void> closed,
  int attempts = 4,
  Duration retryDelay = const Duration(milliseconds: 200),
}) async {
  var isClosed = false;
  final stop = closed.then<bool>((_) {
    isClosed = true;
    throw const BookClosedException();
  })
    ..ignore();

  for (var attempt = 1;; attempt++) {
    // Not raced against [closed]: an answer nobody waits for would hold its
    // connection open.
    final response = await request();
    final body = response.body;
    if (isClosed || !response.isSuccessful || body == null) {
      final unread = body ?? response.error;
      if (unread is Stream<List<int>>) unread.listen(null, onError: (_) {}).cancel().ignore();
      if (isClosed) throw const BookClosedException();
      throw ChopperHttpException(response);
    }

    final pieces = StreamIterator(body);
    try {
      final out = await file.open(mode: FileMode.write);
      try {
        while (await Future.any([pieces.moveNext(), stop])) {
          await out.writeFrom(pieces.current);
        }
      } finally {
        await out.close();
      }
      return;
    } catch (error) {
      pieces.cancel().ignore();
      if (await file.exists()) await file.delete();
      if (!_isDroppedLine(error) || attempt >= attempts) rethrow;
      log('The book stopped coming in (attempt $attempt/$attempts): $error');
    }
    await Future.any([Future.delayed(retryDelay * attempt, () => true), stop]);
  }
}

final bookViewerProvider = StateNotifierProvider<BookViewerNotifier, BookViewerModel>((ref) {
  return BookViewerNotifier(ref);
});

class BookViewerNotifier extends StateNotifier<BookViewerModel> {
  BookViewerNotifier(this.ref) : super(BookViewerModel());

  final Ref ref;

  /// Where the pages of the open book are; null until they are there.
  Directory? _savedDirectory;

  /// Completed when the book being fetched is no longer wanted.
  Completer<void>? _fetching;
  int _fetches = 0;

  bool _leftoversCleared = false;

  void _stopFetching() {
    if (_fetching?.isCompleted == false) _fetching?.complete();
    _fetching = null;
  }

  late final JellyService api = ref.read(jellyApiProvider);

  Future<List<String>?> fetchBook(BookModel? book) async {
    final oldState = state.copyWith();
    _stopFetching();
    final fetching = _fetching = Completer<void>();
    state = state.copyWith(loading: true, book: () => book, pages: const [], currentPage: 0);

    //Stop and cleanup old state
    await _stopPlaybackOldState(oldState);

    final bookId = state.book?.id;
    if (bookId == null || fetching.isCompleted) return null;
    Directory? directory;
    try {
      final tempDir = (await getTemporaryDirectory()).path;
      if (!_leftoversCleared) {
        _leftoversCleared = true;
        unawaited(clearLeftBooks(Directory(tempDir)));
      }
      // One of its own for each fetch: the same book closed and opened again
      // must not have its pages cleared away by the fetch that was stopped.
      directory = await Directory('$tempDir/$_bookFolder$bookId-${_fetches++}').create();
      final bookFile = File('${directory.path}/archive.book');
      try {
        await writeBookArchive(
          request: () => requestBookArchive(api.api.client, bookId),
          file: bookFile,
          closed: fetching.future,
        );
      } catch (error) {
        if (_isDroppedLine(error)) ref.read(connectivityStatusProvider.notifier).reportConnectionFailure();
        rethrow;
      }

      // Unpacking is synchronous file work the size of the whole book - tens
      // or hundreds of megabytes for a comic - so it runs on an isolate of its
      // own instead of freezing the app while it happens.
      final imagesPath = await _extractOnIsolate(bookFile.path, directory.path);
      await bookFile.delete();
      if (fetching.isCompleted) throw const BookClosedException();
      _savedDirectory = directory;
      state = state.copyWith(pages: imagesPath, loading: false);
      return imagesPath;
    } catch (e) {
      log(e.toString());
      if (directory != null) await _deleteDirectory(directory);
      // Closed: the state is another book's by now, or nobody's.
      if (!fetching.isCompleted) state = state.copyWith(pages: const [], loading: false);
    }
    return null;
  }

  Timer? _progressReport;

  /// The page is kept at once; the server hears about it a moment after the
  /// last turn. Flicking through a book used to be one request per page.
  Future<Response?> updatePlayback(int page) async {
    if (state.book == null) return null;
    if (page == state.currentPage) return null;
    state = state.copyWith(currentPage: page);
    _progressReport?.cancel();
    _progressReport = Timer(const Duration(seconds: 2), () {
      _progressReport = null;
      _reportProgress().ignore();
    });
    return null;
  }

  Future<Response?> _reportProgress() {
    if (state.book == null) return Future.value(null);
    return api.sessionsPlayingStoppedPost(
      body: PlaybackStopInfo(
        itemId: state.book?.id,
        mediaSourceId: state.book?.id,
        positionTicks: state.clampedCurrentPage * 10000,
      ),
    );
  }

  Future<Response?> _stopPlaybackOldState(BookViewerModel oldState) async {
    if (oldState.book == null) return null;
    final directory = _savedDirectory;
    // Never opened: reported as closed on its first page, the server forgot
    // where it had been read to.
    if (oldState.pages.isEmpty) return null;

    if (oldState.clampedCurrentPage < oldState.pages.length && oldState.pages.isNotEmpty) {
      await ref.read(userProvider.notifier).markAsPlayed(false, oldState.book?.id ?? "");
    }

    final response = await api.sessionsPlayingStoppedPost(
        body: PlaybackStopInfo(
      itemId: oldState.book?.id,
      mediaSourceId: oldState.book?.id,
      positionTicks: oldState.clampedCurrentPage * 10000,
    ));

    if (oldState.clampedCurrentPage >= oldState.pages.length && oldState.pages.isNotEmpty) {
      await ref.read(userProvider.notifier).markAsPlayed(true, oldState.book?.id ?? "");
    }

    await _cleanUp(oldState.pages, directory);
    return response;
  }

  Future<Response?> stopPlayback() async {
    // [BookViewerModel.loading] stays as it is: the viewer takes the end of
    // it for a book that opened, and would report its page.
    _stopFetching();
    if (state.book == null) return null;
    final pages = state.pages;
    final directory = _savedDirectory;
    // As above. Closed while it was still coming in.
    if (pages.isEmpty) return null;

    if (state.clampedCurrentPage < state.pages.length && state.pages.isNotEmpty) {
      await ref.read(userProvider.notifier).markAsPlayed(false, state.book?.id ?? "");
    }

    final response = await api.sessionsPlayingStoppedPost(
        body: PlaybackStopInfo(
      itemId: state.book?.id,
      mediaSourceId: state.book?.id,
      positionTicks: state.clampedCurrentPage * 10000,
    ));

    if (state.clampedCurrentPage >= state.pages.length && state.pages.isNotEmpty) {
      await ref.read(userProvider.notifier).markAsPlayed(true, state.book?.id ?? "");
    }

    await _cleanUp(pages, directory);
    return response;
  }

  /// Lets go of a book's pages, on disk and as decoded pictures, which would
  /// otherwise take the posters' place in the picture cache.
  Future<void> _cleanUp(List<String> pages, Directory? directory) async {
    for (final page in pages) {
      unawaited(bookPageImage(page).evict());
    }
    if (directory == null) return;
    await _deleteDirectory(directory);
    if (_savedDirectory == directory) _savedDirectory = null;
  }

  Future<void> _deleteDirectory(Directory directory) async {
    try {
      if (await directory.exists()) await directory.delete(recursive: true);
    } catch (e) {
      log(e.toString());
    }
  }

  void setPage(double value) => state = state.copyWith(currentPage: value.toInt());

  void setBook(BookModel book) => state = state.copyWith(
        book: () => book,
      );
}
