import 'package:flutter/material.dart';

import '../app_state.dart';
import '../data/journal.dart';
import '../services/audio_service.dart';
import '../services/on_device_ai.dart';
import 'kami_to_akari.dart';

/// 設定。振り返りの末尾から開く。
/// 1行に1つ、いまの値を見せ、変えるときだけ選択肢を出す。
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return PaperPage(
      title: '設定',
      child: AnimatedBuilder(
        animation: state,
        builder: (context, _) {
          final settings = state.store.settings;
          final parallel = state.store.parallelAudioOk;
          final small = Theme.of(context).textTheme.bodySmall;
          return ListView(
            padding: const EdgeInsets.all(YorunoSpace.l),
            children: [
              _row(
                context,
                key: const ValueKey('setting-night-start'),
                label: '夜の画面にする時刻',
                value: '${settings.nightStartHour}時から',
                onTap: () async {
                  final hour = await _choose<int>(
                    context,
                    title: '夜の画面にする時刻',
                    current: settings.nightStartHour,
                    options: {
                      for (final h in const [20, 21, 22, 23]) h: '$h時から',
                    },
                  );
                  if (hour == null) return;
                  settings.nightStartHour = hour;
                  await state.store.save();
                  state.touch();
                },
              ),
              _row(
                context,
                key: const ValueKey('setting-weather-place'),
                label: '天気の場所',
                value: settings.weatherPlaceName,
                onTap: () async {
                  final name = await _choose<String>(
                    context,
                    title: '天気の場所',
                    current: settings.weatherPlaceName,
                    options: {for (final p in weatherPlaces) p.name: p.name},
                  );
                  if (name == null) return;
                  settings.weatherPlaceName = name;
                  await state.store.save();
                  state.touch();
                },
              ),
              _row(
                context,
                key: const ValueKey('setting-formatting'),
                label: '文の整え方',
                value: state.store.onDeviceCachedStatus ==
                        OnDeviceStatus.needsDownload.name
                    ? '準備できます'
                    : '自動',
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => FormattingScreen(state: state),
                  ),
                ),
              ),
              if (canKeepVoice)
                _row(
                  context,
                  key: const ValueKey('setting-parallel-audio'),
                  label: '声も残す',
                  value: parallel ? 'オン' : 'オフ',
                ),
              // 端末適応（R-02）が発動した端末では、理由と戻す手段を添える。
              if (canKeepVoice && !parallel) ...[
                Text('この端末では同時に録音できなかったため、聞き取りを優先しています。', style: small),
                const SizedBox(height: YorunoSpace.s),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton(
                    key: const ValueKey('setting-parallel-audio-restore'),
                    onPressed: () async {
                      state.store.parallelAudioOk = true;
                      // 同時録音に戻したら、適応発動の知らせ保留も下ろす（R2-01）。
                      // 保留が残ると、次に開いたときに「次からは聞き取りを
                      // 優先します」という実態と違う知らせが出てしまう。
                      state.store.parallelAudioNoticePending = false;
                      await state.store.save();
                      state.touch();
                    },
                    child: const Text('もう一度試す'),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  /// [onTap] が無い行は、いまの状態を見せるだけ（矢印も出さない）。
  Widget _row(
    BuildContext context, {
    required Key key,
    required String label,
    required String value,
    VoidCallback? onTap,
  }) {
    final text = Theme.of(context).textTheme.bodyLarge;
    return PaperRow(
      key: key,
      onTap: onTap,
      leading: Text(label, style: text),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(value, style: text?.copyWith(color: quietInk(context))),
          if (onTap != null)
            Icon(Icons.chevron_right, color: quietInk(context)),
        ],
      ),
    );
  }

  Future<T?> _choose<T>(
    BuildContext context, {
    required String title,
    required T current,
    required Map<T, String> options,
  }) {
    return showModalBottomSheet<T>(
      context: context,
      barrierLabel: '閉じる',
      isScrollControlled: true,
      builder: (context) {
        final theme = Theme.of(context);
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(YorunoSpace.l),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: YorunoSpace.m),
                for (final MapEntry(:key, :value) in options.entries)
                  Semantics(
                    selected: key == current,
                    child: PaperRow(
                      onTap: () => Navigator.of(context).pop(key),
                      leading: Text(
                        value,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          fontWeight: key == current ? FontWeight.bold : null,
                        ),
                      ),
                      trailing: key == current ? const Icon(Icons.check) : null,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 文の整え方。整える機能の状態と、準備・確認・整え直し。
class FormattingScreen extends StatefulWidget {
  const FormattingScreen({super.key, required this.state});

  final AppState state;

  @override
  State<FormattingScreen> createState() => _FormattingScreenState();
}

class _FormattingScreenState extends State<FormattingScreen> {
  bool _busy = false;
  String? _message;

  /// うまくいかなかった理由。画面では平易な言葉だけを出し、
  /// 仕組みの言葉を含む理由は「くわしい記録」に残す。
  String? _reason;

  /// いまの状態（常時表示する。U3-05／U3-14）。
  OnDeviceStatus? _status;

  AppState get _app => widget.state;

  @override
  void initState() {
    super.initState();
    // まずキャッシュ済みの状態を出し、裏で確認し直して更新する。
    final cached = _app.store.onDeviceCachedStatus;
    if (cached != null) _status = OnDeviceStatus.values.asNameMap()[cached];
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  Future<void> _refresh() async {
    try {
      final check = await _app.onDevice.diagnose();
      if (!mounted) return;
      setState(() => _status = check.status);
    } catch (_) {
      // 状態が取れなくても画面は成立させる（表示は「確認中」のまま）。
    }
  }

  String _statusLabel(OnDeviceStatus? status) {
    return switch (status) {
      null => '確認しています…',
      OnDeviceStatus.available => '使えます',
      OnDeviceStatus.needsDownload => '準備が必要です',
      OnDeviceStatus.unavailable => 'この端末では使えません',
      OnDeviceStatus.checkFailed => 'うまく確認できませんでした。「試してみる」で確かめられます。',
    };
  }

  Future<void> _run(
    Future<String> Function() action, {
    bool preparing = false,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _message = null;
      _reason = null;
    });
    try {
      final message = await action();
      if (!mounted) return;
      setState(() => _message = message);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _reason = _app.onDevice.lastError ?? '$e';
        _message = switch (_app.onDevice.lastStatus) {
          OnDeviceStatus.unavailable => 'いまのままでも、記録は残せます。',
          OnDeviceStatus.needsDownload when !preparing => '先に「準備する」を押してね。',
          _ => 'うまくいかなかったよ。時間をおいて、もう一度試してね。',
        };
      });
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          // 操作の結果として状態が変わっていることがあるので出し直す。
          _status = _app.onDevice.lastStatus ?? _status;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final backend = _app.onDevice;
    final log = _app.store.aiLog.reversed.take(10).toList();
    final detail = backend.lastGenerationErrorDetail ?? _reason;

    Widget action(String key, String label, Future<String> Function() run) =>
        OutlinedButton(
          key: ValueKey(key),
          onPressed: _busy
              ? null
              : () => _run(run, preparing: key == 'ai-prepare-button'),
          child: Text(label),
        );

    return PaperPage(
      title: '文の整え方',
      child: ListView(
        padding: const EdgeInsets.all(YorunoSpace.l),
        children: [
          Text(
            '話した言葉を、この端末の中で読みやすく整えます。使えないときも、記録は残ります。',
            style: theme.textTheme.bodyLarge,
          ),
          const SizedBox(height: YorunoSpace.l),
          Text(
            _statusLabel(_status),
            key: const ValueKey('ai-status-line'),
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          // 準備の前に、時間と通信の目安を出す（U3-14）。
          if (_status == OnDeviceStatus.needsDownload) ...[
            const SizedBox(height: YorunoSpace.s),
            Text(
              '準備には少し時間がかかります。Wi-Fiのある場所がおすすめです。',
              key: const ValueKey('ai-prepare-note'),
              style: theme.textTheme.bodyMedium,
            ),
          ],
          const SizedBox(height: YorunoSpace.m),
          Wrap(
            spacing: YorunoSpace.s,
            runSpacing: YorunoSpace.s,
            children: [
              action('ai-prepare-button', '準備する', () async {
                await backend.prepareModel();
                return '準備できたよ。';
              }),
              action('ai-verify-button', '試してみる', () async {
                await backend.verifyGeneration();
                return 'うまく整えられたよ。';
              }),
              action('ai-diagnose-button', '状態を確かめる', () async {
                final check = await backend.diagnose();
                if (check.message.isNotEmpty) _reason = check.message;
                return '確かめたよ。';
              }),
              // あとで整える（U3-08）：整えられなかった夜の記録を後から整え直す。
              action('ai-reformat-button', 'この前の記録を整え直す',
                  _app.reformatLatestPendingFragment),
            ],
          ),
          if (_busy) ...[
            const SizedBox(height: YorunoSpace.m),
            ValueListenableBuilder<double?>(
              valueListenable: _app.aiDownloadProgress,
              builder: (context, progress, _) =>
                  LinearProgressIndicator(value: progress),
            ),
          ],
          if (_message != null) ...[
            const SizedBox(height: YorunoSpace.m),
            Text(
              _message!,
              key: const ValueKey('ai-message'),
              style: theme.textTheme.bodyLarge,
            ),
          ],
          // 例外の生メッセージと処理経路は、困ったときに開く欄にだけ残す。
          if (detail != null || log.isNotEmpty) ...[
            const SizedBox(height: YorunoSpace.l),
            Material(
              type: MaterialType.transparency,
              child: ExpansionTile(
                key: const ValueKey('ai-detail-toggle'),
                tilePadding: EdgeInsets.zero,
                childrenPadding: EdgeInsets.zero,
                title: Text('くわしい記録', style: theme.textTheme.bodyLarge),
                children: [
                  if (detail != null)
                    ListTile(
                      dense: true,
                      title: const Text('最後のエラー'),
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
            ),
          ],
        ],
      ),
    );
  }
}
