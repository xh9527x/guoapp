import 'dart:async';

import 'package:flutter/foundation.dart';

import 'models.dart';

class CatalogUpdates extends ChangeNotifier {
  final _items = <String, Drama>{};
  final _coverRetries = <String, int>{};
  final _dramaListeners = <String, List<VoidCallback>>{};
  final _coverAspectVotes = <String, Map<String, int>>{};
  final _coverAspectMajority = <String, String>{};
  Timer? _aspectNotifyTimer;

  /// 封面多数比例变化的专用通知：列表内容区只听这个，
  /// 不被 publish 等无关通知带着重建网格。
  final coverAspectChanges = ChangeNotifier();
  Drama? latest;

  Drama current(Drama drama) =>
      _items[drama.id] == null ? drama : drama.merge(_items[drama.id]!);

  int coverRevision(String id) => _coverRetries[id] ?? 0;

  void addDramaListener(String id, VoidCallback listener) {
    (_dramaListeners[id] ??= []).add(listener);
  }

  void removeDramaListener(String id, VoidCallback listener) {
    final list = _dramaListeners[id];
    if (list == null) return;
    list.remove(listener);
    if (list.isEmpty) _dramaListeners.remove(id);
  }

  /// 该站源封面的多数宽高比（宽/高），自动档用它定格子高度。
  /// 站内封面基本统一，多数即代表整站；没采到样时默认 16:9。
  double coverAspect(String source) => switch (_coverAspectMajority[source]) {
    '23' => 2 / 3,
    '43' => 4 / 3,
    _ => 16 / 9,
  };

  /// 记一次封面解码尺寸，按 16:9 / 4:3 / 2:3 分桶投票，
  /// 多数桶变化时才通知（收敛后不再抖动）。
  void noteCoverAspect(String source, double aspect) {
    if (!aspect.isFinite || aspect <= 0) return;
    final bucket = aspect >= 1.2
        ? '169'
        : aspect <= 0.85
        ? '23'
        : '43';
    final votes = _coverAspectVotes.putIfAbsent(source, () => <String, int>{});
    votes[bucket] = (votes[bucket] ?? 0) + 1;
    var top = '169';
    var topVotes = -1;
    votes.forEach((key, count) {
      if (count > topVotes) {
        top = key;
        topVotes = count;
      }
    });
    if (_coverAspectMajority[source] != top) {
      _coverAspectMajority[source] = top;
      // 封面解码是爆发式的，多数桶可能连翻几次；合并通知，
      // 免得网格在收敛前反复重建（窗口缩放时尤其明显）。
      _aspectNotifyTimer?.cancel();
      _aspectNotifyTimer = Timer(
        const Duration(milliseconds: 250),
        coverAspectChanges.notifyListeners,
      );
    }
  }

  @override
  void dispose() {
    _aspectNotifyTimer?.cancel();
    coverAspectChanges.dispose();
    super.dispose();
  }

  void publish(Drama drama, {bool retryCover = false}) {
    final previous = _items[drama.id];
    latest = previous?.merge(drama) ?? drama;
    _items[drama.id] = latest!;
    if (retryCover) _coverRetries[drama.id] = coverRevision(drama.id) + 1;
    notifyListeners();
    if (_dramaListeners[drama.id] case final listeners?) {
      for (final listener in List.of(listeners)) {
        listener();
      }
    }
  }
}
