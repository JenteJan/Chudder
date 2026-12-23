/// [value], equal only to itself.
///
/// For a provider's `select`: items are equal when their ids are, so one with
/// new data in it would pass for the one already shown. This tells those
/// apart, and still sees that nothing changed when it is handed the same one.
class Same<T> {
  const Same(this.value);

  final T value;

  @override
  bool operator ==(Object other) => other is Same<T> && identical(other.value, value);

  @override
  int get hashCode => identityHashCode(value);
}
