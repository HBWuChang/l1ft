import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

class RelayQuota {
  final int requests, requestLimit;
  final double duration, durationLimit;
  RelayQuota._(
    this.requests,
    this.requestLimit,
    this.duration,
    this.durationLimit,
  );
  factory RelayQuota.fromJson(Map<String, dynamic> json) {
    final count = json['requests'], limit = json['requestLimit'];
    final elapsed = json['duration'], maximum = json['durationLimit'];
    if (count is! int ||
        limit is! int ||
        limit <= 0 ||
        count < 0 ||
        elapsed is! num ||
        !elapsed.isFinite ||
        elapsed < 0 ||
        maximum is! num ||
        !maximum.isFinite ||
        maximum <= 0) {
      throw const FormatException('Invalid relay usage');
    }
    return RelayQuota._(
      max(0, limit - count),
      limit,
      max(0.0, (maximum - elapsed).toDouble()),
      maximum.toDouble(),
    );
  }
  double get remaining =>
      min(requests / requestLimit, duration / durationLimit);
  String get percent => '${(remaining * 100).toStringAsFixed(1)}%';
}

class QuotaRing extends StatefulWidget {
  final Future<RelayQuota> Function() load;
  const QuotaRing({super.key, required this.load});
  @override
  State<QuotaRing> createState() => _QuotaRingState();
}

class _QuotaRingState extends State<QuotaRing> {
  RelayQuota? value;
  bool loading = false;
  late final Timer refresh;
  @override
  void initState() {
    super.initState();
    fetch();
    refresh = Timer.periodic(const Duration(minutes: 1), (_) => fetch());
  }

  @override
  void dispose() {
    refresh.cancel();
    super.dispose();
  }

  Future<void> fetch() async {
    if (loading) return;
    setState(() => loading = true);
    try {
      value = await widget.load();
    } catch (_) {
      value = null;
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void explain(RelayQuota data) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cloudflare 中转额度'),
        scrollable: true,
        content: Text(
          '今日预计剩余 ${data.percent}\n\n'
          '剩余请求数　${data.requests} / ${data.requestLimit}\n'
          '剩余运行时长　${data.duration.toStringAsFixed(1)} / ${data.durationLimit.toStringAsFixed(0)} GB·s\n\n'
          '圆环显示两项剩余比例中的较低值。每天北京时间 08:00 重置。\n\n'
          '所有用户共享中转额度。估算只统计本功能，可能包含休眠时间，实际用量以 Cloudflare 为准。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final data = value;
    final failed = data == null && !loading;
    final color = data != null && data.remaining < 0.15
        ? colors.error
        : colors.primary;
    final label = data != null
        ? '今日剩余 ${data.percent}'
        : failed
        ? '点击重试'
        : '额度查询中';
    return Tooltip(
      message: failed ? '额度暂不可用，点击重试' : 'Cloudflare 中转额度',
      child: TextButton(
        style: TextButton.styleFrom(
          foregroundColor: color,
          minimumSize: const Size(44, 48),
          padding: const EdgeInsets.symmetric(horizontal: 10),
        ),
        onPressed: data != null
            ? () => explain(data)
            : failed
            ? fetch
            : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (failed)
              const Icon(Icons.help_outline, size: 24)
            else
              SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(
                  value: data?.remaining,
                  strokeWidth: 3,
                  backgroundColor: colors.surfaceContainerHighest,
                  color: color,
                  semanticsLabel: '预计剩余中转额度',
                ),
              ),
            if (MediaQuery.sizeOf(context).width >= 520) ...[
              const SizedBox(width: 10),
              Text(label),
            ],
          ],
        ),
      ),
    );
  }
}
