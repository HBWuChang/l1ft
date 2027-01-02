import 'dart:collection';

import 'package:l1ft_core/l1ft_core.dart';

typedef TransferRange = ({int start, int endExclusive});

/// Files share a single byte axis in manifest order, without chunk padding.
class TransferRangeTracker {
  final _offsets = <int>[];
  final _ends = SplayTreeMap<int, int>();
  final int _total;

  TransferRangeTracker(TransferManifest manifest) : _total = manifest.size {
    var offset = 0;
    for (final entry in manifest.entries) {
      _offsets.add(offset);
      offset += entry.size;
    }
  }

  // The engine delivers unique, non-overlapping blocks, in any order.
  void add(TransferBlock block) {
    if (block.size == 0) return;
    final start = _offsets[block.file] + block.offset;
    final end = start + block.size;
    final previous = _ends.lastKeyBefore(start);
    final left = previous != null && _ends[previous] == start
        ? previous
        : start;
    _ends[left] = _ends.remove(end) ?? end;
  }

  List<TransferRange> snapshot(int bytes) {
    if (_total == 0) return const [];
    // The sender's final ACK also covers outstanding individual ACKs.
    if (bytes == _total) return [(start: 0, endExclusive: _total)];
    return [
      for (final entry in _ends.entries)
        (start: entry.key, endExclusive: entry.value),
    ];
  }
}
