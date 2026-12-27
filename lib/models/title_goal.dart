import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/item_base_model.dart';

/// What titles are being gathered for: a collection, or a label.
class TitleGoal {
  const TitleGoal({
    required this.id,
    required this.name,
    required this.icon,
    required this.suggested,
    required this.set,
    this.alike,
  });

  final String id;
  final String name;
  final IconData icon;

  /// Over the titles suggested for it.
  final String suggested;

  /// What the server can find things alike to, when it is one itself.
  final String? alike;

  /// Puts titles in or takes them out. Returns what went wrong, or null.
  final Future<String?> Function(ProviderContainer container, List<ItemBaseModel> items, {required bool inside}) set;

  @override
  bool operator ==(Object other) => other is TitleGoal && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);
}
