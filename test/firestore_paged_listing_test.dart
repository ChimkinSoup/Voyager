// BUG-816: a pull listed each collection, and the recent operations, in one
// query. Android builds the whole answer in the app's Java heap, so a phone
// catching up on thousands of Gaia messages ran out of memory and closed.

// ignore_for_file: subtype_of_sealed_class

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:voyager/data/remote/firestore_sync_repository.dart';

typedef _Json = Map<String, dynamic>;

/// What the queries of a [_SpyFirestore] asked for, and what to do after one.
class _Spy {
  /// Each query's limit, null for one that had none.
  final limits = <int?>[];

  /// Run once the query of that index has been answered.
  final after = <int, Future<void> Function()>{};

  /// Queries whose answer drops its first document, as a delete still waiting
  /// to be sent does.
  final shortened = <int>{};

  /// Queries answered from the cache.
  final cached = <int>{};
}

class _SpyFirestore implements FirebaseFirestore {
  _SpyFirestore(this._inner, this._spy);
  final FirebaseFirestore _inner;
  final _Spy _spy;

  @override
  CollectionReference<_Json> collection(String path) =>
      _SpyQuery(_inner.collection(path), _spy);

  @override
  Future<void> waitForPendingWrites() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SpyQuery implements CollectionReference<_Json> {
  _SpyQuery(this._inner, this._spy, [this._limit]);
  final Query<_Json> _inner;
  final _Spy _spy;
  final int? _limit;

  @override
  Query<_Json> where(
    Object field, {
    Object? isEqualTo,
    Object? isNotEqualTo,
    Object? isLessThan,
    Object? isLessThanOrEqualTo,
    Object? isGreaterThan,
    Object? isGreaterThanOrEqualTo,
    Object? arrayContains,
    Iterable<Object?>? arrayContainsAny,
    Iterable<Object?>? whereIn,
    Iterable<Object?>? whereNotIn,
    bool? isNull,
  }) => _SpyQuery(
    isGreaterThan != null
        ? _inner.where(field, isGreaterThan: isGreaterThan)
        : _inner.where(field, isGreaterThanOrEqualTo: isGreaterThanOrEqualTo),
    _spy,
    _limit,
  );

  @override
  Query<_Json> orderBy(Object field, {bool descending = false}) =>
      _SpyQuery(_inner.orderBy(field, descending: descending), _spy, _limit);

  @override
  Query<_Json> startAfterDocument(DocumentSnapshot<Object?> document) =>
      _SpyQuery(_inner.startAfterDocument(document), _spy, _limit);

  @override
  Query<_Json> limit(int limit) => _SpyQuery(_inner.limit(limit), _spy, limit);

  @override
  Future<QuerySnapshot<_Json>> get([GetOptions? options]) async {
    final index = _spy.limits.length;
    _spy.limits.add(_limit);
    final answer = await _inner.get(options);
    await _spy.after[index]?.call();
    return _SpySnapshot(
      _spy.shortened.contains(index) ? answer.docs.sublist(1) : answer.docs,
      _spy.cached.contains(index),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SpySnapshot implements QuerySnapshot<_Json> {
  _SpySnapshot(this.docs, this._fromCache);

  @override
  final List<QueryDocumentSnapshot<_Json>> docs;
  final bool _fromCache;

  @override
  SnapshotMetadata get metadata => _SpyMetadata(_fromCache);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SpyMetadata implements SnapshotMetadata {
  _SpyMetadata(this.isFromCache);

  @override
  final bool isFromCache;

  @override
  bool get hasPendingWrites => false;
}

void main() {
  const collection = 'gaia_messages';
  final start = DateTime.utc(2026, 12, 1);
  late FakeFirebaseFirestore server;
  late _Spy spy;
  late FirestoreSyncRepository repository;

  String id(int n) => 'm${n.toString().padLeft(4, '0')}';
  DateTime at(int minute) => start.add(Duration(minutes: minute));

  Future<void> put(
    String name, {
    DateTime? written,
    String text = 'hi',
    String to = collection,
  }) => server.doc('users/u/$to/$name').set({
    'id': name,
    'documentId': 'doc-$name',
    'parts': [
      {'type': 'text', 'text': text},
    ],
    if (written != null) '_serverWrittenAt': Timestamp.fromDate(written),
  });

  setUp(() {
    server = FakeFirebaseFirestore();
    spy = _Spy();
    repository = FirestoreSyncRepository(_SpyFirestore(server, spy), 'u');
  });

  test('a full listing comes in pages and misses nothing', () async {
    for (var n = 0; n < 600; n++) {
      await put(id(n), written: at(600 - n));
    }
    // From before the write time existed.
    await put('m9999');

    final listed = await repository.listChangedDocuments(collection);

    expect(listed.documents.map((doc) => doc.id), [
      for (var n = 0; n < 600; n++) id(n),
      'm9999',
    ]);
    expect(listed.documents.first.data, isNot(contains('_serverWrittenAt')));
    expect(listed.newestWrite, at(600));
    expect(listed.fromServer, isTrue);
    expect(spy.limits, isNot(contains(null)));
    expect(spy.limits.length, greaterThan(3));
  });

  test('large documents make for smaller pages', () async {
    final text = 'x' * (100 * 1024);
    for (var n = 0; n < 260; n++) {
      await put(id(n), written: at(n), text: text);
    }

    final listed = await repository.listChangedDocuments(collection);

    expect(listed.documents, hasLength(260));
    // The newest write, the first page, then ~8 MB at a time.
    expect(spy.limits, [1, 250, 81, 81]);
  });

  test('a full listing keeps its mark below a write it missed', () async {
    for (var n = 0; n < 300; n++) {
      await put(id(n), written: at(n));
    }
    // Query 0 reads the newest write and query 1 the first page, which this
    // lands in once it has been read.
    spy.after[1] = () => put('m0000a', written: at(1000));

    final full = await repository.listChangedDocuments(collection);
    expect(full.documents.map((doc) => doc.id), isNot(contains('m0000a')));
    expect(full.newestWrite, at(299));

    final next = await repository.listChangedDocuments(
      collection,
      since: full.newestWrite,
    );
    expect(next.documents.map((doc) => doc.id), ['m0000a']);
  });

  test('an incremental listing pages in the order of the writes', () async {
    for (var n = 0; n < 600; n++) {
      await put(id(n), written: at(600 - n));
    }
    // Rewritten once the first page, which held it, has been read.
    spy.after[0] = () => put(id(599), written: at(1000), text: 'edited');

    final listed = await repository.listChangedDocuments(
      collection,
      since: start,
    );

    expect(listed.documents, hasLength(600));
    final edited = listed.documents.singleWhere((doc) => doc.id == id(599));
    expect((edited.data['parts'] as List).single['text'], 'edited');
    expect(listed.newestWrite, at(1000));
    expect(spy.limits, isNot(contains(null)));
  });

  test('a page cut short by an unsent delete does not end the read', () async {
    for (var n = 0; n < 300; n++) {
      await put(id(n), written: at(n));
    }
    spy.shortened.add(1);

    final listed = await repository.listChangedDocuments(collection);

    expect(listed.documents, hasLength(299));
    expect(listed.documents.last.id, id(299));
  });

  test('one page from the cache makes the listing not the server\'s', () async {
    for (var n = 0; n < 300; n++) {
      await put(id(n), written: at(n));
    }
    spy.cached.add(2);

    final listed = await repository.listChangedDocuments(collection);

    expect(listed.fromServer, isFalse);
  });

  test('recent operations are read in pages', () async {
    for (var n = 0; n < 600; n++) {
      await put(id(n), written: at(n), to: 'sync_operations');
    }

    final ids = await repository.listOperationDocumentIdsSince(at(100));

    expect(ids, {for (var n = 100; n < 600; n++) 'doc-${id(n)}'});
    expect(spy.limits, isNot(contains(null)));

    spy.cached.add(spy.limits.length + 1);
    await expectLater(
      repository.listOperationDocumentIdsSince(at(100)),
      throwsA(isA<FirebaseException>()),
    );
  });
}
