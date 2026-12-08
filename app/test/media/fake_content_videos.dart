import 'package:app/media/content_videos.dart';

/// 假的相簿位置操作：記下保留中的權限。
class FakeContentVideos implements ContentVideos {
  final held = <String>{};
  final released = <String>[];
  final stats = <String, ContentStat>{};
  Object? error;
  String? picked;

  void _check() {
    if (error case final e?) throw e;
  }

  @override
  Future<String?> pick() async {
    _check();
    return picked;
  }

  @override
  Future<void> take(String uri) async {
    _check();
    held.add(uri);
  }

  @override
  Future<void> release(String uri) async {
    _check();
    released.add(uri);
    held.remove(uri);
  }

  @override
  Future<List<String>> persisted() async {
    _check();
    return held.toList();
  }

  @override
  Future<ContentStat> stat(String uri) async {
    _check();
    final stat = stats[uri];
    if (stat == null) throw StateError('打不開 $uri');
    return stat;
  }
}
