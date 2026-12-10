import 'package:flutter/material.dart';

import '../app_state.dart';
import '../core/day_boundary.dart';
import '../data/journal.dart';
import '../services/on_device_ai.dart';
import 'sheet_view.dart';

/// 振り返り画面。記録のある日だけを並べる（未記録日は何も出さない）。
/// 週の要約は、本人が開いたときだけ表示する。
/// 末尾に端末AIの診断節（状態確認／モデルを準備／生成を試す）を置く
/// （画面は3つのまま増やさない。ガイド Step 7 の3点セット）。
class ReviewScreen extends StatefulWidget {
  const ReviewScreen({
    super.key,
    required this.sheets,
    required this.now,
    this.state,
  });

  final List<DaySheet> sheets;
  final DateTime now;

  /// 端末AIの診断節に使うアプリ状態。無い場合は節を出さない。
  final AppState? state;

  @override
  State<ReviewScreen> createState() => _ReviewScreenState();
}

class _ReviewScreenState extends State<ReviewScreen> {
  bool _weekOpen = false;
  bool _aiBusy = false;
  String? _aiMessage;

  /// 端末AIの現在の状態（常時表示する。U3-05／U3-14）。
  OnDeviceStatus? _aiStatus;

  /// カレンダーの表示月（今月からの月数オフセット。U3-09）。
  int _monthOffset = 0;

  List<DaySheet> get _recorded =>
      widget.sheets.where((s) => s.fragments.isNotEmpty).toList();

  @override
  void initState() {
    super.initState();
    final state = widget.state;
    if (state != null) {
      // まずキャッシュ済みの状態を出し、裏で確認し直して更新する。
      final cached = state.store.onDeviceCachedStatus;
      if (cached != null) {
        _aiStatus = OnDeviceStatus.values.asNameMap()[cached];
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _refreshAiStatus();
      });
    }
  }

  Future<void> _refreshAiStatus() async {
    final state = widget.state;
    if (state == null) return;
    try {
      final check = await state.onDevice.diagnose();
      if (!mounted) return;
      setState(() => _aiStatus = check.status);
    } catch (_) {
      // 状態が取れなくても画面は成立させる（表示は「未確認」のまま）。
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final recorded = _recorded;
    if (recorded.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          const SizedBox(height: 96),
          const Center(child: Text('まだ記録はありません。')),
          if (widget.state != null) ..._aiSection(context),
          if (widget.state != null) ..._settingsSection(context),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        _calendar(context),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          key: const ValueKey('week-summary-button'),
          onPressed: () => setState(() => _weekOpen = !_weekOpen),
          icon: const Icon(Icons.calendar_view_week_outlined),
          label: Text(_weekOpen ? '今週のまとめを閉じる' : '今週のまとめを見る'),
        ),
        if (_weekOpen) ..._weekSummary(context),
        const SizedBox(height: 8),
        for (final sheet in recorded)
          Container(
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.14),
                ),
              ),
            ),
            child: ListTile(
              key: ValueKey('review-${sheet.dayKey}'),
              // 帳面の行頭には小さな朱の印（灯った印）。
              leading: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary,
                  shape: BoxShape.circle,
                ),
              ),
              title: Text(sheet.title),
              subtitle: Text(
                sheet.summaryLines(maxLines: 1).map((l) => l.text).join(),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              // 日付は朱で。
              trailing: Text(
                sheet.dayKey.substring(5),
                style: TextStyle(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
              onTap: () => _openSheet(context, sheet),
            ),
          ),
        if (widget.state != null) ..._aiSection(context),
        if (widget.state != null) ..._settingsSection(context),
      ],
    );
  }

  // --- 端末AIの診断節（3点セット＋診断詳細） ---

  String _statusLabel(OnDeviceStatus status) {
    return switch (status) {
      OnDeviceStatus.available => '使えます',
      OnDeviceStatus.needsDownload => 'モデルの準備が必要です',
      OnDeviceStatus.unavailable => 'この端末では使えません',
      // 文言は平易に（U3-14）。
      OnDeviceStatus.checkFailed => 'うまく確認できませんでした（「生成を試す」と実際に試せます）',
    };
  }

  Future<void> _runAiAction(Future<String> Function() action) async {
    if (_aiBusy) return;
    setState(() {
      _aiBusy = true;
      _aiMessage = null;
    });
    try {
      final message = await action();
      if (!mounted) return;
      setState(() => _aiMessage = message);
    } catch (e) {
      if (!mounted) return;
      final backend = widget.state?.onDevice;
      setState(() => _aiMessage = backend?.lastError ?? '$e');
    } finally {
      if (mounted) setState(() => _aiBusy = false);
      // 操作の結果として状態が変わっていることがあるので出し直す。
      final status = widget.state?.onDevice.lastStatus;
      if (mounted && status != null) {
        setState(() => _aiStatus = status);
      }
    }
  }

  List<Widget> _aiSection(BuildContext context) {
    final theme = Theme.of(context);
    final state = widget.state!;
    final backend = state.onDevice;
    final log = state.store.aiLog.reversed.take(10).toList();
    final detail = backend.lastGenerationErrorDetail;
    return [
      const SizedBox(height: 28),
      const Divider(),
      const SizedBox(height: 8),
      Text(
        '端末AI',
        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
      ),
      const SizedBox(height: 4),
      Text(
        '整えるときに、端末の中のAI（$onDeviceModelName）を使います。'
        '使えないときは今までどおりの整え方になります。',
        style: theme.textTheme.bodySmall,
      ),
      const SizedBox(height: 8),
      // 現在の状態は能動的に確認しなくても常時見える（U3-05／U3-14）。
      Text(
        _aiStatus == null
            ? 'いまの状態：確認中…'
            : 'いまの状態：${_statusLabel(_aiStatus!)}',
        key: const ValueKey('ai-status-line'),
        style: theme.textTheme.bodyMedium,
      ),
      // モデル準備の事前説明（U3-14：押す前に時間と通信の目安を出す）。
      if (_aiStatus == OnDeviceStatus.needsDownload) ...[
        const SizedBox(height: 4),
        Text(
          'モデルの準備には少し時間がかかります。Wi-Fiのある場所がおすすめです。',
          key: const ValueKey('ai-prepare-note'),
          style: theme.textTheme.bodySmall,
        ),
      ],
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        children: [
          OutlinedButton(
            key: const ValueKey('ai-diagnose-button'),
            onPressed: _aiBusy
                ? null
                : () => _runAiAction(() async {
                      final check = await backend.diagnose();
                      final label = _statusLabel(check.status);
                      return check.message.isEmpty
                          ? label
                          : '$label\n${check.message}';
                    }),
            child: const Text('状態を確認'),
          ),
          OutlinedButton(
            key: const ValueKey('ai-prepare-button'),
            onPressed: _aiBusy
                ? null
                : () => _runAiAction(() async {
                      await backend.prepareModel();
                      return 'モデルを準備できたよ。';
                    }),
            child: const Text('モデルを準備'),
          ),
          OutlinedButton(
            key: const ValueKey('ai-verify-button'),
            onPressed: _aiBusy
                ? null
                : () => _runAiAction(() async {
                      await backend.verifyGeneration();
                      return '生成できたよ。端末AIで整えられます。';
                    }),
            child: const Text('生成を試す'),
          ),
          // あとで整える（U3-08）：一時的にAI整形が失敗した夜の記録を、
          // 後から端末AIで整え直す。
          OutlinedButton(
            key: const ValueKey('ai-reformat-button'),
            onPressed: _aiBusy
                ? null
                : () => _runAiAction(
                      () => state.reformatLatestPendingFragment(),
                    ),
            child: const Text('この前の記録を整え直す'),
          ),
        ],
      ),
      if (_aiBusy)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: ValueListenableBuilder<double?>(
            valueListenable: state.aiDownloadProgress,
            builder: (context, progress, _) => LinearProgressIndicator(
              value: progress,
            ),
          ),
        ),
      if (_aiMessage != null)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(_aiMessage!, key: const ValueKey('ai-message')),
        ),
      // 診断詳細：ネイティブ例外の生メッセージと処理経路の記録は
      // ここにだけ保全し、通常の文面には出さない。
      if (detail != null || log.isNotEmpty)
        ExpansionTile(
          key: const ValueKey('ai-detail-toggle'),
          title: Text('診断詳細', style: theme.textTheme.bodyMedium),
          children: [
            if (detail != null)
              ListTile(
                dense: true,
                title: const Text('最後の生成エラー'),
                subtitle: Text(detail),
              ),
            for (final r in log)
              ListTile(
                dense: true,
                title: Text(
                  '${r.at.month}/${r.at.day} '
                  '${r.at.hour.toString().padLeft(2, '0')}:${r.at.minute.toString().padLeft(2, '0')} '
                  '${r.kind == 'format' ? '整形' : '要約の選択'}：'
                  '${r.route == 'onDevice' ? '端末AI' : 'ルール'}',
                ),
                subtitle: r.detail == null ? null : Text(r.detail!),
              ),
          ],
        ),
    ];
  }

  // --- 設定節（U3-07：画面を増やさず、振り返りの末尾に置く） ---

  List<Widget> _settingsSection(BuildContext context) {
    final theme = Theme.of(context);
    final state = widget.state!;
    final settings = state.store.settings;
    return [
      const SizedBox(height: 28),
      const Divider(),
      const SizedBox(height: 8),
      Text(
        '設定',
        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
      ),
      const SizedBox(height: 8),
      Text('夜仕様のはじまり', style: theme.textTheme.bodyMedium),
      const SizedBox(height: 4),
      Wrap(
        key: const ValueKey('setting-night-start'),
        spacing: 8,
        children: [
          for (final hour in const [20, 21, 22, 23])
            ChoiceChip(
              label: Text('$hour時から'),
              selected: settings.nightStartHour == hour,
              onSelected: (_) async {
                settings.nightStartHour = hour;
                await state.store.save();
                state.touch();
                if (mounted) setState(() {});
              },
            ),
        ],
      ),
      const SizedBox(height: 12),
      Text('天気の場所', style: theme.textTheme.bodyMedium),
      const SizedBox(height: 4),
      Wrap(
        key: const ValueKey('setting-weather-place'),
        spacing: 8,
        children: [
          for (final place in weatherPlaces)
            ChoiceChip(
              label: Text(place.name),
              selected: settings.weatherPlaceName == place.name,
              onSelected: (_) async {
                settings.weatherPlaceName = place.name;
                await state.store.save();
                state.touch();
                if (mounted) setState(() {});
              },
            ),
        ],
      ),
      const SizedBox(height: 12),
      Text('声の同時録音', style: theme.textTheme.bodyMedium),
      const SizedBox(height: 4),
      // 端末適応（R-02）の状態表示と、戻す手段。適応が発動した端末では
      // ここから本人が同時録音を試し直せる。
      if (state.store.parallelAudioOk)
        Text(
          '聞き取りと同時に、声も録音しています。',
          style: theme.textTheme.bodySmall,
        )
      else ...[
        Text(
          'この端末では同時利用がうまくいかなかったため、聞き取りを優先しています。',
          style: theme.textTheme.bodySmall,
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('setting-parallel-audio-restore'),
            onPressed: () async {
              state.store.parallelAudioOk = true;
              // 同時録音に戻したら、適応発動の知らせ保留も下ろす（R2-01）。
              // 保留が残ると、次に開いたときに「次からは聞き取りを
              // 優先します」という実態と違う知らせが出てしまう。
              state.store.parallelAudioNoticePending = false;
              await state.store.save();
              state.touch();
              if (mounted) setState(() {});
            },
            child: const Text('同時録音をもう一度試す'),
          ),
        ),
      ],
    ];
  }

  void _openSheet(BuildContext context, DaySheet sheet) {
    final state = widget.state;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          // タイトルは生の日付文字列でなく、1枚側と同じ日付表記に統一する（M-12）。
          appBar: AppBar(title: Text(formatSheetDateLabel(sheet.dayDate))),
          body: SheetView(
            sheet: sheet,
            audioService: state?.audio,
            audioPathFor: state?.audioPathFor,
          ),
        ),
      ),
    );
  }

  /// 月カレンダー。印が付くのは記録のある日だけ。
  /// 未記録日はただの日付として並び、欠落として見せない（I-10）。
  /// 月は前後に移動できる（U3-09。未来の月へは進めない）。
  Widget _calendar(BuildContext context) {
    final theme = Theme.of(context);
    final nowDay = journalDayFor(widget.now);
    final base = DateTime(nowDay.year, nowDay.month + _monthOffset, 1);
    final first = DateTime(base.year, base.month, 1);
    final daysInMonth = DateTime(base.year, base.month + 1, 0).day;
    final offset = first.weekday - 1; // 月曜始まり
    final recordedByKey = {for (final s in _recorded) s.dayKey: s};
    final cells = <Widget>[];
    for (var i = 0; i < offset; i++) {
      cells.add(const SizedBox.shrink());
    }
    for (var d = 1; d <= daysInMonth; d++) {
      final key = dayKeyOf(DateTime(base.year, base.month, d, 12));
      final sheet = recordedByKey[key];
      if (sheet == null) {
        cells.add(Center(
          child: Text('$d', style: theme.textTheme.bodyMedium),
        ));
      } else {
        // 記録のある日だけ、小さな朱の印（灯った印）が付く。
        // 未記録日はただの日付として並び、欠落として見せない（I-10）。
        cells.add(InkWell(
          key: ValueKey('calendar-$key'),
          borderRadius: BorderRadius.circular(20),
          onTap: () => _openSheet(context, sheet),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                '$d',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 2),
              Container(
                key: ValueKey('seal-$key'),
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ),
        ));
      }
    }
    const weekdays = ['月', '火', '水', '木', '金', '土', '日'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '${base.year}年${base.month}月',
              style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
            ),
            const Spacer(),
            IconButton(
              key: const ValueKey('calendar-prev'),
              icon: const Icon(Icons.chevron_left),
              onPressed: () => setState(() => _monthOffset--),
            ),
            IconButton(
              key: const ValueKey('calendar-next'),
              icon: const Icon(Icons.chevron_right),
              onPressed: _monthOffset >= 0
                  ? null
                  : () => setState(() => _monthOffset++),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            for (final w in weekdays)
              Expanded(
                child: Center(
                  child: Text(w, style: theme.textTheme.bodySmall),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        GridView.count(
          crossAxisCount: 7,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: cells,
        ),
      ],
    );
  }

  List<Widget> _weekSummary(BuildContext context) {
    final theme = Theme.of(context);
    final today = journalDayFor(widget.now);
    final weekSheets = _recorded.where((s) {
      final diff = today.difference(s.dayDate).inDays;
      return diff >= 0 && diff < 7;
    }).toList();
    if (weekSheets.isEmpty) {
      return const [Padding(padding: EdgeInsets.all(12), child: Text('今週の記録はまだありません。'))];
    }
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
        child: Text('今週のまとめ（各日の抽出）',
            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold)),
      ),
      for (final sheet in weekSheets)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
          child: Text(
            '${sheet.dayKey.substring(5)} ${sheet.title} — '
            '${sheet.summaryLines(maxLines: 1).map((l) => l.text).join()}',
          ),
        ),
    ];
  }
}
