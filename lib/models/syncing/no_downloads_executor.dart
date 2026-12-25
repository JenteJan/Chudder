import 'package:drift/backends.dart';

/// Stands in for the downloads' database where nothing can be downloaded: in
/// a browser. Every question is answered at once with nothing, and what is
/// written goes nowhere.
///
/// The real one there is SQLite itself, fetched - a megabyte - and started
/// the first time a page or the play button asked whether something is
/// downloaded, which it never is.
class NoDownloadsExecutor extends TransactionExecutor {
  @override
  SqlDialect get dialect => SqlDialect.sqlite;

  @override
  Future<bool> ensureOpen(QueryExecutorUser user) async => true;

  @override
  Future<List<Map<String, Object?>>> runSelect(String statement, List<Object?> args) async => const [];

  @override
  Future<int> runInsert(String statement, List<Object?> args) async => 0;

  @override
  Future<int> runUpdate(String statement, List<Object?> args) async => 0;

  @override
  Future<int> runDelete(String statement, List<Object?> args) async => 0;

  @override
  Future<void> runCustom(String statement, [List<Object?>? args]) async {}

  @override
  Future<void> runBatched(BatchedStatements statements) async {}

  @override
  TransactionExecutor beginTransaction() => this;

  @override
  QueryExecutor beginExclusive() => this;

  @override
  bool get supportsNestedTransactions => true;

  @override
  Future<void> send() async {}

  @override
  Future<void> rollback() async {}
}
