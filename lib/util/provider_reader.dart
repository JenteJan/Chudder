import 'package:flutter_riverpod/misc.dart';

/// Reads a provider: `ref.read` of a widget or a provider, or
/// `ProviderContainer.read` - for helpers that only read, whoever calls them,
/// and for work that outlives the widget that started it.
typedef ProviderReader = T Function<T>(ProviderListenable<T> provider);
