import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/bootstrap/platform/base_app_wrapper.dart';
import 'package:chudder/util/browser/browser.dart';

class WebAppWrapper extends BaseAppWrapper {
  const WebAppWrapper({super.key, required super.builder});

  @override
  ConsumerState<WebAppWrapper> createState() => _WebAppWrapperState();
}

class _WebAppWrapperState extends BaseAppWrapperState<WebAppWrapper> {
  @override
  bool get enableNotifications => false;

  @override
  Future<void> platformInit() async {
    suppressBrowserContextMenu();
  }
}
