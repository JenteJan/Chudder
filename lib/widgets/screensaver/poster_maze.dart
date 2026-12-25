import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/providers/api_provider.dart';
import 'package:chudder/util/fladder_image.dart';

/// How many posters the maze is walled with. A dozen is plenty of variety
/// for a corridor, and each one costs a decode and memory on a television.
const int kPosterMazePosters = 12;

/// How tall a poster is decoded for a wall. Walls are drawn a few pixels a
/// column at a low resolution; more would be memory nobody can see.
const int kPosterMazeDecodeHeight = 256;

/// Films and shows with a poster, in a random order, for the maze's walls.
final posterMazeArtProvider = FutureProvider.autoDispose<List<ItemBaseModel>>((ref) async {
  final response = await ref
      .read(jellyApiProvider)
      .itemsGet(
        recursive: true,
        includeItemTypes: [BaseItemKind.movie, BaseItemKind.series],
        imageTypes: [ImageType.primary],
        enableImageTypes: [ImageType.primary],
        imageTypeLimit: 1,
        sortBy: [ItemSortBy.random],
        limit: kPosterMazePosters,
        enableTotalRecordCount: false,
      );
  return (response.body?.items ?? []).where((item) => item.images?.primary != null).toList();
});

/// A grid maze with exactly one way between any two cells: no loops, nothing
/// walled off. Cells are numbered `x + y * width`.
class Maze {
  Maze._(this.width, this.height, this._open);

  /// Carved by a recursive backtracker: from a cell, into a random neighbour
  /// not yet visited, back up when there is none. It makes the long winding
  /// corridors the walk needs; done with a stack of its own rather than
  /// recursion, so a large maze cannot run out of stack.
  factory Maze.generate(int width, int height, math.Random random) {
    assert(width > 0 && height > 0);
    final open = Uint8List(width * height);
    final visited = List<bool>.filled(width * height, false);
    final stack = <int>[0];
    visited[0] = true;
    final choices = <int>[];
    while (stack.isNotEmpty) {
      final cell = stack.last;
      final x = cell % width, y = cell ~/ width;
      choices.clear();
      if (x + 1 < width && !visited[cell + 1]) choices.add(cell + 1);
      if (x > 0 && !visited[cell - 1]) choices.add(cell - 1);
      if (y + 1 < height && !visited[cell + width]) choices.add(cell + width);
      if (y > 0 && !visited[cell - width]) choices.add(cell - width);
      if (choices.isEmpty) {
        stack.removeLast();
        continue;
      }
      final next = choices[random.nextInt(choices.length)];
      // The passage is stored on the cell to its west or north.
      if (next == cell + 1) open[cell] |= _east;
      if (next == cell - 1) open[next] |= _east;
      if (next == cell + width) open[cell] |= _south;
      if (next == cell - width) open[next] |= _south;
      visited[next] = true;
      stack.add(next);
    }
    return Maze._(width, height, open);
  }

  static const int _east = 1;
  static const int _south = 2;

  final int width;
  final int height;
  final Uint8List _open;

  int get cellCount => width * height;

  bool openEast(int x, int y) => x + 1 < width && _open[x + y * width] & _east != 0;
  bool openSouth(int x, int y) => y + 1 < height && _open[x + y * width] & _south != 0;

  /// The cells one step from [cell].
  List<int> neighbours(int cell) {
    final x = cell % width, y = cell ~/ width;
    return [
      if (openEast(x, y)) cell + 1,
      if (x > 0 && openEast(x - 1, y)) cell - 1,
      if (openSouth(x, y)) cell + width,
      if (y > 0 && openSouth(x, y - 1)) cell - width,
    ];
  }

  /// How many steps every cell is from [from], -1 for none.
  List<int> distancesFrom(int from) {
    final distance = List<int>.filled(cellCount, -1);
    final queue = Queue<int>()..add(from);
    distance[from] = 0;
    while (queue.isNotEmpty) {
      final cell = queue.removeFirst();
      for (final next in neighbours(cell)) {
        if (distance[next] != -1) continue;
        distance[next] = distance[cell] + 1;
        queue.add(next);
      }
    }
    return distance;
  }

  /// The way from [from] to [to], both ends included.
  List<int> route(int from, int to) {
    final distance = distancesFrom(to);
    final path = [from];
    var cell = from;
    while (cell != to) {
      cell = neighbours(cell).firstWhere((next) => distance[next] == distance[cell] - 1);
      path.add(cell);
    }
    return path;
  }

  /// The maze as blocks for the raycaster: twice as many and one more each
  /// way, a cell's centre at odd coordinates and walls everywhere between.
  int get blocksWide => width * 2 + 1;
  int get blocksHigh => height * 2 + 1;

  bool solid(int bx, int by) {
    if (bx <= 0 || by <= 0 || bx >= blocksWide - 1 || by >= blocksHigh - 1) return true;
    final oddX = bx.isOdd, oddY = by.isOdd;
    if (oddX && oddY) return false;
    if (!oddX && !oddY) return true;
    // Between two cells: open where a passage was carved.
    if (oddY) return !openEast((bx - 1) ~/ 2, (by - 1) ~/ 2);
    return !openSouth((bx - 1) ~/ 2, (by - 1) ~/ 2);
  }
}

/// The camera: walks the longest way through a maze, turning at each corner,
/// then starts on a new one. Positions are in blocks, see [Maze.solid].
class MazeWalker {
  MazeWalker({math.Random? random, this.cellsWide = 8, this.cellsHigh = 8}) : _random = random ?? math.Random() {
    _newMaze();
  }

  final math.Random _random;
  final int cellsWide;
  final int cellsHigh;

  /// Blocks a second ahead, and radians a second around.
  static const double walkSpeed = 1.6;
  static const double turnSpeed = 2.6;

  /// How long the view fades out at the end of a maze and in on the next.
  static const double fadeTime = 0.6;

  late Maze maze;
  late List<Offset> _route;
  int _next = 1;
  double x = 0;
  double y = 0;
  double angle = 0;

  /// Mazes walked so far, the current one included.
  int mazes = 0;

  /// Which poster each wall block carries, shuffled per maze.
  int _posterSeed = 0;

  double _sinceStart = 0;
  double _untilEnd = double.infinity;

  void _newMaze() {
    maze = Maze.generate(cellsWide, cellsHigh, _random);
    mazes++;
    _posterSeed = _random.nextInt(1 << 30);
    // The two cells furthest apart: the longest walk this maze has.
    final first = _farthest(maze.distancesFrom(_random.nextInt(maze.cellCount)));
    final last = _farthest(maze.distancesFrom(first));
    _route = [
      for (final cell in maze.route(first, last)) Offset((cell % maze.width) * 2 + 1.5, (cell ~/ maze.width) * 2 + 1.5),
    ];
    x = _route[0].dx;
    y = _route[0].dy;
    final ahead = _route[1] - _route[0];
    angle = math.atan2(ahead.dy, ahead.dx);
    _next = 1;
    _sinceStart = 0;
    _untilEnd = double.infinity;
  }

  static int _farthest(List<int> distance) {
    var best = 0;
    for (var cell = 1; cell < distance.length; cell++) {
      if (distance[cell] > distance[best]) best = cell;
    }
    return best;
  }

  /// How dark the view is: faded in at the start, out at the end.
  double get fade {
    final inFade = 1 - (_sinceStart / fadeTime).clamp(0.0, 1.0);
    final outFade = _untilEnd.isFinite ? 1 - (_untilEnd / fadeTime).clamp(0.0, 1.0) : 0.0;
    return math.max(inFade, outFade);
  }

  /// The poster slot for a wall block, out of [slots].
  int posterFor(int bx, int by, int slots) {
    final hash = (bx * 73856093) ^ (by * 19349663) ^ _posterSeed;
    return (hash & 0x3fffffff) % slots;
  }

  /// Moves on by [dt] seconds.
  void step(double dt) {
    _sinceStart += dt;
    if (_untilEnd.isFinite) {
      _untilEnd -= dt;
      if (_untilEnd <= 0) _newMaze();
      return;
    }
    var left = dt;
    // A frame can cover a corner and the start of the next straight.
    while (left > 1e-6 && _next < _route.length) {
      final target = _route[_next];
      final toward = math.atan2(target.dy - y, target.dx - x);
      final turn = _wrap(toward - angle);
      if (turn.abs() > 1e-3) {
        // Eases into the last few degrees, so a turn settles rather than
        // stops dead.
        final rate = math.min(turnSpeed, 0.6 + turn.abs() * 6);
        final needed = turn.abs() / rate;
        if (needed > left) {
          angle += turn.sign * rate * left;
          return;
        }
        angle = toward;
        left -= needed;
        continue;
      }
      angle = toward;
      final distance = (target - Offset(x, y)).distance;
      final travel = walkSpeed * left;
      if (travel < distance) {
        x += math.cos(angle) * travel;
        y += math.sin(angle) * travel;
        return;
      }
      x = target.dx;
      y = target.dy;
      left -= distance / walkSpeed;
      _next++;
    }
    if (_next >= _route.length) _untilEnd = fadeTime;
  }

  static double _wrap(double a) {
    while (a > math.pi) {
      a -= 2 * math.pi;
    }
    while (a < -math.pi) {
      a += 2 * math.pi;
    }
    return a;
  }
}

/// Draws what the [walker] sees, a classic raycaster: one ray per column at
/// a low resolution, each wall column a strip cut from a poster. The strips
/// of one poster go to the canvas as a single atlas call, so a frame is a
/// handful of draws whatever the size of the screen, and needs no shader -
/// a television's small GPU barely notices it.
class PosterMazePainter extends CustomPainter {
  PosterMazePainter({required this.walker, required this.posters, super.repaint});

  final MazeWalker walker;

  /// One per poster slot, null while it loads.
  final List<ui.Image?> posters;

  /// Half the view's width as seen from the eye: about 77 degrees across.
  static const double _plane = 0.8;

  /// A wall's height for its width of one, tall enough for a 2:3 poster to
  /// hang across most of it with dark frame either side.
  static const double _wallHeight = 1.2;
  static const double _posterWidth = _wallHeight / 1.5;
  static const double _frame = (1 - _posterWidth) / 2;

  static const Color ceiling = Color(0xFF14171D);
  static const Color floor = Color(0xFF2B2622);
  static const Color _frameColor = Color(0xFF1E1A17);
  static const Color _bareWall = Color(0xFF59606B);

  /// Beyond this many blocks a wall is black.
  static const double _fogDistance = 9;

  /// Columns across: a few pixels each.
  static int columnsFor(double width) => (width / 3).ceil().clamp(64, 320);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final w = size.width, h = size.height;
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h / 2), Paint()..color = ceiling);
    canvas.drawRect(Rect.fromLTWH(0, h / 2, w, h / 2), Paint()..color = floor);

    final columns = columnsFor(w);
    final columnWidth = w / columns;
    // The same scale across as up: a square stays square on any screen.
    final projection = w / (2 * _plane);
    final dirX = math.cos(walker.angle), dirY = math.sin(walker.angle);
    final planeX = -dirY * _plane, planeY = dirX * _plane;
    final maze = walker.maze;
    final slots = posters.length;

    final strips = List<_Strips?>.filled(slots, null);
    final flat = _FlatColumns(columns * 2);

    for (var column = 0; column < columns; column++) {
      final cameraX = 2 * (column + 0.5) / columns - 1;
      final rayX = dirX + planeX * cameraX, rayY = dirY + planeY * cameraX;
      var mapX = walker.x.floor(), mapY = walker.y.floor();
      final deltaX = rayX == 0 ? 1e30 : (1 / rayX).abs();
      final deltaY = rayY == 0 ? 1e30 : (1 / rayY).abs();
      final stepX = rayX < 0 ? -1 : 1, stepY = rayY < 0 ? -1 : 1;
      var sideX = rayX < 0 ? (walker.x - mapX) * deltaX : (mapX + 1 - walker.x) * deltaX;
      var sideY = rayY < 0 ? (walker.y - mapY) * deltaY : (mapY + 1 - walker.y) * deltaY;
      var side = 0;
      // A maze is closed all round, but a bound keeps a bad position from
      // looping forever.
      for (var guard = 0; guard < 128; guard++) {
        if (sideX < sideY) {
          sideX += deltaX;
          mapX += stepX;
          side = 0;
        } else {
          sideY += deltaY;
          mapY += stepY;
          side = 1;
        }
        if (maze.solid(mapX, mapY)) break;
      }
      final distance = math.max(1e-3, side == 0 ? sideX - deltaX : sideY - deltaY);
      var along = side == 0 ? walker.y + distance * rayY : walker.x + distance * rayX;
      along -= along.floorToDouble();
      // Each face read the same way from in front of it, so no poster is
      // mirrored.
      if (side == 0 && rayX < 0 || side == 1 && rayY > 0) along = 1 - along;

      final height = projection * _wallHeight / distance;
      final top = (h - height) / 2;
      final left = column * columnWidth;
      // Faces across the view darker than faces ahead, and all of it into
      // the dark with distance.
      final light = (side == 1 ? 0.72 : 1.0) * (1 - distance / _fogDistance).clamp(0.0, 1.0);

      final u = (along - _frame) / _posterWidth;
      final slot = slots == 0 ? -1 : walker.posterFor(mapX, mapY, slots);
      final image = slot < 0 ? null : posters[slot];
      if (u < 0 || u >= 1 || image == null) {
        flat.add(left, top, columnWidth, height, _shade(u < 0 || u >= 1 ? _frameColor : _bareWall, light));
        continue;
      }
      final imageWidth = image.width.toDouble(), imageHeight = image.height.toDouble();
      final scale = height / imageHeight;
      // A sliver a little over the column's width, so neighbouring strips
      // overlap rather than leave hairlines between them.
      final sourceWidth = math.min(imageWidth, (columnWidth + 0.75) / scale);
      final sourceLeft = math.min(u * imageWidth, imageWidth - sourceWidth);
      (strips[slot] ??= _Strips(
        columns,
      )).add(scale, left, top, sourceLeft, sourceWidth, imageHeight, _shade(Colors.white, light));
    }

    flat.draw(canvas);
    final paint = Paint()..filterQuality = FilterQuality.low;
    for (var slot = 0; slot < slots; slot++) {
      final batch = strips[slot];
      if (batch != null) batch.draw(canvas, posters[slot]!, paint);
    }

    final fade = walker.fade;
    if (fade > 0) {
      canvas.drawRect(Offset.zero & size, Paint()..color = Color.fromRGBO(0, 0, 0, fade));
    }
  }

  static int _shade(Color color, double light) {
    int channel(double c) => (c * 255 * light).round().clamp(0, 255);
    return 0xFF000000 | channel(color.r) << 16 | channel(color.g) << 8 | channel(color.b);
  }

  @override
  bool shouldRepaint(PosterMazePainter oldDelegate) =>
      oldDelegate.walker != walker || !listEquals(oldDelegate.posters, posters);
}

/// One poster's wall strips for a frame, in the layout [Canvas.drawRawAtlas]
/// takes.
class _Strips {
  _Strips(int capacity)
    : _transforms = Float32List(capacity * 4),
      _rects = Float32List(capacity * 4),
      _colors = Int32List(capacity);

  final Float32List _transforms;
  final Float32List _rects;
  final Int32List _colors;
  int _count = 0;

  void add(double scale, double x, double y, double sourceLeft, double sourceWidth, double sourceHeight, int color) {
    final i = _count * 4;
    _transforms[i] = scale;
    _transforms[i + 1] = 0;
    _transforms[i + 2] = x;
    _transforms[i + 3] = y;
    _rects[i] = sourceLeft;
    _rects[i + 1] = 0;
    _rects[i + 2] = sourceLeft + sourceWidth;
    _rects[i + 3] = sourceHeight;
    _colors[_count] = color;
    _count++;
  }

  void draw(Canvas canvas, ui.Image image, Paint paint) {
    canvas.drawRawAtlas(
      image,
      Float32List.sublistView(_transforms, 0, _count * 4),
      Float32List.sublistView(_rects, 0, _count * 4),
      Int32List.sublistView(_colors, 0, _count),
      BlendMode.modulate,
      null,
      paint,
    );
  }
}

/// Wall columns without a poster - the frames between them, and walls whose
/// poster has not arrived - as two triangles each, in one draw.
class _FlatColumns {
  _FlatColumns(int capacity) : _positions = Float32List(capacity * 12), _colors = Int32List(capacity * 6);

  final Float32List _positions;
  final Int32List _colors;
  int _count = 0;

  void add(double x, double y, double width, double height, int color) {
    if (_count * 6 >= _colors.length) return;
    final right = x + width + 0.5, bottom = y + height;
    final p = _count * 12;
    _positions
      ..[p] = x
      ..[p + 1] = y
      ..[p + 2] = right
      ..[p + 3] = y
      ..[p + 4] = x
      ..[p + 5] = bottom
      ..[p + 6] = right
      ..[p + 7] = y
      ..[p + 8] = right
      ..[p + 9] = bottom
      ..[p + 10] = x
      ..[p + 11] = bottom;
    _colors.fillRange(_count * 6, _count * 6 + 6, color);
    _count++;
  }

  void draw(Canvas canvas) {
    if (_count == 0) return;
    final vertices = ui.Vertices.raw(
      VertexMode.triangles,
      Float32List.sublistView(_positions, 0, _count * 12),
      colors: Int32List.sublistView(_colors, 0, _count * 6),
    );
    canvas.drawVertices(vertices, BlendMode.dst, Paint());
    vertices.dispose();
  }
}

/// The maze screensaver: a walk through a maze walled with posters from the
/// library, after the desktop screensaver of the nineties.
///
/// Kept cheap for a television: drawn some [fps] times a second, posters
/// decoded small, and nothing drawn at all while its ticker is muted (the app
/// in the background, or the screensaver taken away).
class PosterMaze extends ConsumerStatefulWidget {
  const PosterMaze({this.fps = 30, this.random, super.key});

  final int fps;

  /// For tests: the same mazes every run.
  final math.Random? random;

  @override
  ConsumerState<PosterMaze> createState() => _PosterMazeState();
}

class _PosterMazeState extends ConsumerState<PosterMaze> with SingleTickerProviderStateMixin {
  late final MazeWalker _walker = MazeWalker(random: widget.random);
  late final Ticker _ticker = createTicker(_tick);
  final _Frames _frames = _Frames();
  Duration? _lastFrame;
  Timer? _rest;

  List<ui.Image?> _posters = const [];
  final List<ImageInfo?> _infos = [];
  final List<(ImageStream, ImageStreamListener)> _streams = [];
  List<ItemBaseModel>? _loadedFor;

  @override
  void initState() {
    super.initState();
    _ticker.start();
  }

  @override
  void dispose() {
    _rest?.cancel();
    _ticker.dispose();
    _frames.dispose();
    _release();
    super.dispose();
  }

  void _tick(Duration elapsed) {
    final now = SchedulerBinding.instance.currentFrameTimeStamp;
    final since = now - (_lastFrame ?? now);
    _lastFrame = now;
    // A ticker left running asks for a frame at every vsync, and the engine
    // draws the whole screen again for each, moved or not. So it rests until
    // shortly before the next step is due, and takes the vsync after that.
    _ticker.stop();
    _rest = Timer(Duration(microseconds: Duration.microsecondsPerSecond * 5 ~/ (widget.fps * 6)), _ticker.start);
    // A long gap (the ticker muted, a slow frame) is not a leap across the maze.
    _walker.step(math.min(since.inMicroseconds / Duration.microsecondsPerSecond, 0.1));
    _frames.frame();
  }

  void _release() {
    for (final (stream, listener) in _streams) {
      stream.removeListener(listener);
    }
    _streams.clear();
    for (final info in _infos) {
      info?.dispose();
    }
    _infos.clear();
  }

  void _load(List<ItemBaseModel> items) {
    if (identical(items, _loadedFor)) return;
    _loadedFor = items;
    _release();
    final count = math.min(items.length, kPosterMazePosters);
    _infos.addAll(List.filled(count, null));
    _posters = List.filled(count, null);
    final configuration = createLocalImageConfiguration(context);
    for (var slot = 0; slot < count; slot++) {
      final provider = decodedSmaller(
        items[slot].images!.primary!.imageProvider,
        (provider) => ResizeImage(provider, height: kPosterMazeDecodeHeight, policy: ResizeImagePolicy.fit),
      );
      final stream = provider.resolve(configuration);
      final listener = ImageStreamListener(
        (info, _) {
          if (!mounted) return info.dispose();
          _infos[slot]?.dispose();
          _infos[slot] = info;
          setState(() => _posters = [for (final info in _infos) info?.image]);
        },
        // A poster that does not come leaves its walls bare.
        onError: (_, _) {},
      );
      stream.addListener(listener);
      _streams.add((stream, listener));
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(posterMazeArtProvider).value;
    if (items != null) _load(items);
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.infinite,
        painter: PosterMazePainter(walker: _walker, posters: _posters, repaint: _frames),
      ),
    );
  }
}

class _Frames extends ChangeNotifier {
  void frame() => notifyListeners();
}
