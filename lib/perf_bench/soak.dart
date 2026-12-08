import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'package:chudder/perf_bench/perf_bench_io.dart';

/// What the soak driver (chudder-lab/tools/soak, reached through tool/lab)
/// talks to while a benchmark app is up: a way to run more bench steps, and a
/// census of what the app holds. Only registered in benchmark mode, and only
/// reachable through the VM service of a debug or profile build.
///
/// - `ext.chudder.soak.run` `steps=<json list>`: runs the steps as the
///   config's own are run, and answers their results.
/// - `ext.chudder.soak.census`: elements, render objects and layers by type,
///   focus nodes, the image cache, running animations, the bench's own
///   history and the process's memory.
class SoakService {
  static void register(PerfBench bench) {
    registerExtension('ext.chudder.soak.run', (method, params) async {
      final run = bench.runSteps;
      if (run == null) {
        return ServiceExtensionResponse.error(
          ServiceExtensionResponse.extensionError,
          'not ready',
        );
      }
      final steps = (jsonDecode(params['steps'] ?? '[]') as List)
          .cast<Map<String, dynamic>>();
      try {
        final results = await run(steps);
        return ServiceExtensionResponse.result(
          jsonEncode({'results': results}),
        );
      } catch (e, stack) {
        return ServiceExtensionResponse.error(
          ServiceExtensionResponse.extensionError,
          '$e\n$stack',
        );
      }
    });
    registerExtension('ext.chudder.soak.census', (method, params) async {
      return ServiceExtensionResponse.result(jsonEncode(census(bench)));
    });
    // Lets go of every decoded picture, as low memory mode does when the
    // player opens: what is left after it is memory the images do not explain.
    registerExtension('ext.chudder.soak.releaseImages', (method, params) async {
      final cache = PaintingBinding.instance.imageCache;
      final before = {
        'count': cache.currentSize,
        'bytes': cache.currentSizeBytes,
        'live': cache.liveImageCount,
      };
      cache.clear();
      cache.clearLiveImages();
      return ServiceExtensionResponse.result(jsonEncode({'before': before}));
    });
    _announceVmService(bench);
  }

  /// Writes where the VM service listens beside the run's output, for the
  /// driver to connect to: a profile build started without `flutter run`
  /// prints it nowhere it could be read.
  static Future<void> _announceVmService(PerfBench bench) async {
    final info = await Service.getInfo();
    final uri = info.serverWebSocketUri;
    if (uri == null) return;
    final file = File('${bench.config.outputPath}.vmservice');
    file.parent.createSync(recursive: true);
    file.writeAsStringSync('$uri', flush: true);
  }

  static Map<String, dynamic> census(PerfBench bench) {
    final elements = <String, int>{};
    var elementCount = 0;
    var offstageElements = 0;
    void visit(Element element, bool offstage) {
      elementCount++;
      if (offstage) offstageElements++;
      final type = element.widget.runtimeType.toString();
      elements[type] = (elements[type] ?? 0) + 1;
      final widget = element.widget;
      final hidden =
          offstage ||
          (widget is Offstage && widget.offstage) ||
          (widget is TickerMode && !widget.enabled);
      element.visitChildren((child) => visit(child, hidden));
    }

    final root = WidgetsBinding.instance.rootElement;
    if (root != null) visit(root, false);

    final renderObjects = <String, int>{};
    var renderCount = 0;
    final layers = <String, int>{};
    var layerCount = 0;
    void visitRender(RenderObject object) {
      renderCount++;
      final type = object.runtimeType.toString();
      renderObjects[type] = (renderObjects[type] ?? 0) + 1;
      object.visitChildren(visitRender);
    }

    void visitLayer(Layer layer) {
      layerCount++;
      final type = layer.runtimeType.toString();
      layers[type] = (layers[type] ?? 0) + 1;
      if (layer is ContainerLayer) {
        var child = layer.firstChild;
        while (child != null) {
          visitLayer(child);
          child = child.nextSibling;
        }
      }
    }

    for (final view in RendererBinding.instance.renderViews) {
      visitRender(view);
      // Not debugLayer: that one answers only in debug builds.
      // ignore: invalid_use_of_protected_member
      final layer = view.layer;
      if (layer != null) visitLayer(layer);
    }

    final cache = PaintingBinding.instance.imageCache;
    final focus = FocusManager.instance.rootScope.descendants.length;
    Map<String, int> big(Map<String, int> counts, int min) =>
        Map.fromEntries(counts.entries.where((e) => e.value >= min));

    return {
      'unix_ms': DateTime.now().millisecondsSinceEpoch,
      'elements': elementCount,
      'offstage_elements': offstageElements,
      'render_objects': renderCount,
      'layers': layerCount,
      'focus_nodes': focus,
      'transient_callbacks': SchedulerBinding.instance.transientCallbackCount,
      'image_cache': {
        'count': cache.currentSize,
        'bytes': cache.currentSizeBytes,
        'live': cache.liveImageCount,
        'pending': cache.pendingImageCount,
        'max_count': cache.maximumSize,
        'max_bytes': cache.maximumSizeBytes,
      },
      'rss_bytes': ProcessInfo.currentRss,
      'max_rss_bytes': ProcessInfo.maxRss,
      'bench_frames': bench.binding.frames.length,
      'bench_requests': bench.http.requests.length,
      'elements_by_type': big(elements, 3),
      'render_objects_by_type': big(renderObjects, 3),
      'layers_by_type': layers,
    };
  }
}
