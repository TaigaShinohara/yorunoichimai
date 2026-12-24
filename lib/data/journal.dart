import 'dart:convert';
import 'dart:io';

import '../core/day_boundary.dart';
import '../core/metrics.dart';
import '../core/onboarding.dart';
import '../core/text_formatter.dart';

/// 記録の断片（1回の録音／1回の静かモード入力）。
enum FragmentSource { voice, quiet }

class Fragment {
  Fragment({
    required this.id,
    required this.createdAt,
    required this.source,
    required this.rawText,
    this.editedText,
    this.aiFormattedText,
    this.aiSummaryIndices,
    this.audioFileName,
  }) : correctedText = correctText(rawText);

  Fragment._restored({
    required this.id,
    required this.createdAt,
    required this.source,
    required this.rawText,
    required this.correctedText,
    required this.editedText,
    required this.aiFormattedText,
    required this.aiSummaryIndices,
    required this.audioFileName,
  });

  final String id;
  final DateTime createdAt;
  final FragmentSource source;

  /// 原文（正本）。音声認識結果そのまま／静かモードの入力そのまま。
  /// 確認画面で編集しても、ここは絶対に上書きしない（I-01）。
  final String rawText;

  /// 整えた本文（原文からの言い淀み除去のみ）。
  final String correctedText;

  /// 確認画面で利用者が編集した場合の文。原文とは別に保持し、
  /// 未編集なら null（I-01：編集は原文を上書きしない）。
  final String? editedText;

  /// 端末AIの整形文。検証ゲート（AiFormatGate）を通った場合だけ入る。
  /// 原文・ルール整形とは別に保持し、採用経路が後から追えるようにする。
  /// 「あとで整える」（U3-08）で後から入ることがあるため可変にする。
  String? aiFormattedText;

  /// 端末AIが選んだ要約の文番号（この断片の本文の文番号）。
  /// 要約文そのものは保持しない（表示は必ず本文の文そのもの＝抽出型）。
  /// 利用者が本文を編集した断片では使わない（文対応がずれるため）。
  /// 「あとで整える」で後から入ることがあるため可変にする。
  List<int>? aiSummaryIndices;

  /// 録音した音声ファイルの名前（アプリ文書フォルダ内の audio/ 配下の
  /// 相対名）。録音できなかった／静かモードの断片では null（U3-06）。
  /// 認識が失敗した夜でも、音声だけの断片として「1枚」が成立する。
  final String? audioFileName;

  /// 音声だけの断片か（文字起こしが無い）。
  bool get isAudioOnly => rawText.trim().isEmpty && audioFileName != null;

  /// 「1枚」の本文として表示する文
  /// （編集＞端末AI整形＞ルール整形の順で優先）。
  String get bodyText => editedText ?? aiFormattedText ?? correctedText;

  Map<String, dynamic> toJson() => {
        'id': id,
        'createdAt': createdAt.toIso8601String(),
        'source': source.name,
        'rawText': rawText,
        'correctedText': correctedText,
        'editedText': editedText,
        'aiFormattedText': aiFormattedText,
        'aiSummaryIndices': aiSummaryIndices,
        'audioFileName': audioFileName,
      };

  factory Fragment.fromJson(Map<String, dynamic> json) {
    final indices = <int>[
      for (final v in (json['aiSummaryIndices'] as List? ?? []))
        if (v is int) v,
    ];
    return Fragment._restored(
      id: json['id'] as String,
      createdAt: DateTime.parse(json['createdAt'] as String),
      source: FragmentSource.values.byName(json['source'] as String? ?? 'voice'),
      rawText: json['rawText'] as String? ?? '',
      correctedText: json['correctedText'] as String? ?? '',
      editedText: json['editedText'] as String?,
      aiFormattedText: json['aiFormattedText'] as String?,
      aiSummaryIndices: indices.isEmpty ? null : indices,
      // 旧データには無い（null）＝後方互換。
      audioFileName: json['audioFileName'] as String?,
    );
  }
}

/// 出所つき要約行（どの断片の何番目の文か）。
class SheetSummaryLine {
  const SheetSummaryLine({
    required this.text,
    required this.fragmentId,
    required this.sentenceIndex,
  });
  final String text;
  final String fragmentId;
  final int sentenceIndex;
}

/// 「今日の1枚」。
class DaySheet {
  DaySheet({
    required this.dayKey,
    List<Fragment>? fragments,
    List<String>? contextChips,
    this.chipsFetchedAt,
  })  : fragments = fragments ?? [],
        contextChips = contextChips ?? [];

  /// 6:00区切りの日キー（yyyy-MM-dd）。
  final String dayKey;
  final List<Fragment> fragments;
  final List<String> contextChips;

  /// 文脈チップを取得した時刻（対象日の明示用、U3-12）。
  /// チップはその日の最初の取得を正として固定するので、この時刻も最初のもの。
  DateTime? chipsFetchedAt;

  DateTime get dayDate => DateTime.parse(dayKey);

  /// 全断片の整えた本文を時刻順につないだもの。
  String get combinedCorrected =>
      fragments.map((f) => f.correctedText).where((t) => t.isNotEmpty).join('\n');

  /// 全断片の本文（編集があれば編集後の文）を時刻順につないだもの。
  String get combinedBody =>
      fragments.map((f) => f.bodyText).where((t) => t.isNotEmpty).join('\n');

  String get title {
    if (fragments.isEmpty) return '無題';
    final first = fragments.first;
    // 音声だけの断片（認識失敗でも声は残した夜）は、その旨を題にする。
    if (first.bodyText.trim().isEmpty && first.audioFileName != null) {
      return '声だけの記録';
    }
    return makeTitle(first.bodyText);
  }

  /// すべての文を、話した順に並べたもの（出所つき）。
  List<SheetSummaryLine> get allLines => [
        for (final f in fragments)
          for (final (i, text) in splitSentences(f.bodyText).indexed)
            SheetSummaryLine(text: text, fragmentId: f.id, sentenceIndex: i),
      ];

  /// 抽出型要約（出所つき）。断片をまたいで最大3行。
  /// sentenceIndex はその断片の本文（bodyText）の文番号。
  /// 端末AIが文番号を選んだ断片があれば、その選択を優先する
  /// （AIは番号を選ぶだけ。要約文は必ず本文の文そのもの）。
  /// 利用者が編集した断片のAI選択は、文対応がずれるため使わない。
  List<SheetSummaryLine> summaryLines({int maxLines = 3}) {
    // 全文を通し番号の文リストにしてから抽出する。
    final all = allLines;
    // 端末AIが選んだ文（通し番号）。1件でもあればAI選択を正とする。
    final aiChosen = <int>{};
    var offset = 0;
    for (final f in fragments) {
      final sentences = splitSentences(f.bodyText);
      final ai = f.aiSummaryIndices;
      if (ai != null && f.editedText == null) {
        for (final i in ai) {
          if (i >= 0 && i < sentences.length) aiChosen.add(offset + i);
        }
      }
      offset += sentences.length;
    }
    if (all.length <= maxLines) return all;
    if (aiChosen.isNotEmpty) {
      final ordered = aiChosen.toList()..sort();
      return [for (final i in ordered.take(maxLines)) all[i]];
    }
    final chosen = <int>{0};
    final rest = [for (var i = 1; i < all.length; i++) i]
      ..sort((a, b) => all[b].text.length.compareTo(all[a].text.length));
    for (final i in rest) {
      if (chosen.length >= maxLines) break;
      chosen.add(i);
    }
    final ordered = chosen.toList()..sort();
    return [for (final i in ordered) all[i]];
  }

  Map<String, dynamic> toJson() => {
        'dayKey': dayKey,
        'fragments': fragments.map((f) => f.toJson()).toList(),
        'contextChips': contextChips,
        'chipsFetchedAt': chipsFetchedAt?.toIso8601String(),
      };

  factory DaySheet.fromJson(Map<String, dynamic> json) {
    return DaySheet(
      dayKey: json['dayKey'] as String,
      fragments: [
        for (final f in (json['fragments'] as List? ?? []))
          Fragment.fromJson(f as Map<String, dynamic>),
      ]..sort((a, b) => a.createdAt.compareTo(b.createdAt)),
      contextChips: [
        for (final c in (json['contextChips'] as List? ?? [])) c.toString(),
      ],
      chipsFetchedAt: DateTime.tryParse(json['chipsFetchedAt'] as String? ?? ''),
    );
  }
}

/// 端末AIの処理経路の内部記録（診断用。画面には出さない）。
/// どの経路（端末AI／ルール）で処理したかと、倒した理由を残す。
class AiProcessingRecord {
  const AiProcessingRecord({
    required this.at,
    required this.kind,
    required this.route,
    this.detail,
  });

  final DateTime at;

  /// 'format'（整形）| 'summary'（要約の文番号選択）
  final String kind;

  /// 'onDevice' | 'rule'
  final String route;

  /// ルールへ倒した理由など（診断詳細用）。
  final String? detail;

  Map<String, dynamic> toJson() => {
        'at': at.toIso8601String(),
        'kind': kind,
        'route': route,
        'detail': detail,
      };

  factory AiProcessingRecord.fromJson(Map<String, dynamic> json) {
    return AiProcessingRecord(
      at: DateTime.tryParse(json['at'] as String? ?? '') ?? DateTime(2026),
      kind: json['kind'] as String? ?? 'format',
      route: json['route'] as String? ?? 'rule',
      detail: json['detail'] as String?,
    );
  }
}

/// 天気の観測地点の候補（設定節で選ぶ。U3-07）。
class WeatherPlace {
  const WeatherPlace(this.name, this.latitude, this.longitude);
  final String name;
  final double latitude;
  final double longitude;
}

/// 設定で選べる天気の地点（既定は大阪＝従来の固定値）。
const weatherPlaces = <WeatherPlace>[
  WeatherPlace('大阪', 34.6937, 135.5023),
  WeatherPlace('東京', 35.6762, 139.6503),
  WeatherPlace('名古屋', 35.1815, 136.9066),
  WeatherPlace('福岡', 33.5902, 130.4017),
  WeatherPlace('札幌', 43.0618, 141.3545),
  WeatherPlace('那覇', 26.2124, 127.6809),
];

/// 夜の画面にする時刻の既定。
const defaultNightStartHour = 21;

/// 利用者の個人設定（コンセプト「対象」節：既定値は個人設定として
/// 変えられる。U3-07）。置き場は振り返り末尾の設定節。
class UserSettings {
  UserSettings({
    this.nightStartHour = defaultNightStartHour,
    this.weatherPlaceName = '大阪',
  });

  /// 夜仕様の時間帯のはじまり（時）。終わりは「1枚」の区切りと同じ6:00。
  int nightStartHour;

  /// 天気の観測地点（[weatherPlaces] の名前）。
  String weatherPlaceName;

  WeatherPlace get weatherPlace {
    for (final p in weatherPlaces) {
      if (p.name == weatherPlaceName) return p;
    }
    return weatherPlaces.first;
  }

  Map<String, dynamic> toJson() => {
        'nightStartHour': nightStartHour,
        'weatherPlaceName': weatherPlaceName,
      };

  factory UserSettings.fromJson(Map<String, dynamic> json) {
    final hour = json['nightStartHour'] as int? ?? 21;
    return UserSettings(
      nightStartHour: (hour >= 18 && hour <= 23) ? hour : 21,
      weatherPlaceName: json['weatherPlaceName'] as String? ?? '大阪',
    );
  }
}

/// 整形待ちの下書き（U3-04）。整形を始める前に原文を端末内へ先行保存し、
/// 整形中にアプリが閉じても原文が消えないようにする。
/// 保存が完了するか、本人が破棄したら消える。
class PendingDraft {
  PendingDraft({
    required this.rawText,
    required this.startedAt,
    required this.source,
    this.audioFileName,
  });

  /// 原文そのまま。
  final String rawText;

  /// 入力を始めた時刻（断片の時刻の正。U3-11）。
  final DateTime startedAt;
  final FragmentSource source;

  /// 併用録音できた音声ファイル名（あれば）。
  final String? audioFileName;

  Map<String, dynamic> toJson() => {
        'rawText': rawText,
        'startedAt': startedAt.toIso8601String(),
        'source': source.name,
        'audioFileName': audioFileName,
      };

  factory PendingDraft.fromJson(Map<String, dynamic> json) {
    return PendingDraft(
      rawText: json['rawText'] as String? ?? '',
      startedAt:
          DateTime.tryParse(json['startedAt'] as String? ?? '') ?? DateTime(2026),
      source: FragmentSource.values.byName(json['source'] as String? ?? 'voice'),
      audioFileName: json['audioFileName'] as String?,
    );
  }
}

/// 端末内JSONストア。シート・完走率カウンタ・手動切替を1ファイルに持つ。
/// 外部送信は一切しない。
class JournalStore {
  JournalStore(this.file);

  /// テスト用：ファイルに触らないインメモリストア。
  /// 既定では、初回の案内を終えた状態にする。
  JournalStore.inMemory({bool onboarded = true}) : file = null {
    if (onboarded) onboarding.version = onboardingVersion;
  }

  final File? file;
  final List<DaySheet> sheets = [];
  CompletionMetrics metrics = CompletionMetrics();
  bool? manualNightOverride;
  DateTime? manualNightSetAt;

  /// 端末AIの処理経路の記録（新しい順ではなく時系列順。保持は直近50件）。
  final List<AiProcessingRecord> aiLog = [];

  /// 端末AIの状態確認キャッシュ（OnDeviceStatus の name）。
  /// unavailable／needsDownload の確定状態の再確認を省くために持つ。
  String? onDeviceCachedStatus;
  String? onDeviceCachedMessage;

  /// 初回の案内の記録（完了・答え・着いたページ）。
  OnboardingRecord onboarding = OnboardingRecord();

  /// 個人設定（U3-07）。
  UserSettings settings = UserSettings();

  /// 整形待ちの下書き（U3-04）。整形開始前に原文を先行保存する。
  PendingDraft? pendingDraft;

  /// 今日画面の「端末AIの準備ができます」の一回だけの案内を出したか（U3-05）。
  bool aiPrepareHintShown = false;

  /// マイク許可の事前の一文を出したか（U3-15。初回だけ）。
  bool micIntroShown = false;

  /// 録音（MediaRecorder）と音声認識の同時利用がこの端末で成立したか。
  /// 同時利用の競合と判断できる認識エラーが併用録音中に実際に届いた
  /// 場合だけ false に倒し、以後は同時録音をやめて認識を優先する
  /// （U3-06 の端末適応。発動条件は v0.1.9 で限定した＝R-02）。
  bool parallelAudioOk = true;

  /// 端末適応が発動したことを、まだ本人へ伝えていないか（R-02）。
  /// 発動時に立て、今日画面で一度だけ知らせたら下ろす。
  /// 振り返りの設定節から同時録音に戻した場合も下ろす（戻した後に
  /// 実態と違う知らせを出さない。R2-01）。
  /// 戻す手段は振り返りの設定節（声の同時録音）にある。
  bool parallelAudioNoticePending = false;

  void addAiRecord(AiProcessingRecord record) {
    aiLog.add(record);
    if (aiLog.length > 50) {
      aiLog.removeRange(0, aiLog.length - 50);
    }
  }

  Future<void> load() async {
    final f = file;
    if (f == null) return;
    if (!await f.exists()) return;
    try {
      final decoded = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      sheets
        ..clear()
        ..addAll([
          for (final s in (decoded['sheets'] as List? ?? []))
            DaySheet.fromJson(s as Map<String, dynamic>),
        ])
        ..sort((a, b) => b.dayKey.compareTo(a.dayKey));
      final m = decoded['metrics'];
      if (m is Map<String, dynamic>) metrics = CompletionMetrics.fromJson(m);
      manualNightOverride = decoded['manualNightOverride'] as bool?;
      final setAt = decoded['manualNightSetAt'] as String?;
      manualNightSetAt = setAt == null ? null : DateTime.tryParse(setAt);
      aiLog
        ..clear()
        ..addAll([
          for (final r in (decoded['aiLog'] as List? ?? []))
            AiProcessingRecord.fromJson(r as Map<String, dynamic>),
        ]);
      onDeviceCachedStatus = decoded['onDeviceCachedStatus'] as String?;
      onDeviceCachedMessage = decoded['onDeviceCachedMessage'] as String?;
      final s = decoded['settings'];
      if (s is Map<String, dynamic>) settings = UserSettings.fromJson(s);
      final o = decoded['onboarding'];
      if (o is Map<String, dynamic>) {
        onboarding = OnboardingRecord.fromJson(o);
      } else if (sheets.isNotEmpty) {
        // 案内ができる前から使っている人には出さない。
        onboarding.version = onboardingVersion;
      }
      final d = decoded['pendingDraft'];
      pendingDraft =
          d is Map<String, dynamic> ? PendingDraft.fromJson(d) : null;
      aiPrepareHintShown = decoded['aiPrepareHintShown'] as bool? ?? false;
      micIntroShown = decoded['micIntroShown'] as bool? ?? false;
      parallelAudioOk = decoded['parallelAudioOk'] as bool? ?? true;
      parallelAudioNoticePending =
          decoded['parallelAudioNoticePending'] as bool? ?? false;
    } catch (_) {
      // 壊れたファイルで記録導線を止めない（空から始める）。
      sheets.clear();
    }
  }

  Future<void> save() async {
    final f = file;
    if (f == null) return;
    await f.parent.create(recursive: true);
    final data = {
      'sheets': sheets.map((s) => s.toJson()).toList(),
      'metrics': metrics.toJson(),
      'manualNightOverride': manualNightOverride,
      'manualNightSetAt': manualNightSetAt?.toIso8601String(),
      'aiLog': aiLog.map((r) => r.toJson()).toList(),
      'onDeviceCachedStatus': onDeviceCachedStatus,
      'onDeviceCachedMessage': onDeviceCachedMessage,
      'onboarding': onboarding.toJson(),
      'settings': settings.toJson(),
      'pendingDraft': pendingDraft?.toJson(),
      'aiPrepareHintShown': aiPrepareHintShown,
      'micIntroShown': micIntroShown,
      'parallelAudioOk': parallelAudioOk,
      'parallelAudioNoticePending': parallelAudioNoticePending,
    };
    await f.writeAsString(jsonEncode(data));
  }

  DaySheet? sheetFor(String dayKey) {
    for (final s in sheets) {
      if (s.dayKey == dayKey) return s;
    }
    return null;
  }

  /// 断片を追加する。同日のシートへ時刻順に統合し、保存後も区切り内なら
  /// 追記として「1枚」を更新する。
  /// 文脈チップは、その日の最初の取得を正として固定する（U3-12：
  /// 追記のたびに足すと、同日に「晴れ」と「雨」が混在してしまうため）。
  /// すでにチップがある日は、後からの取得では上書きも追加もしない。
  Future<DaySheet> addFragment(
    Fragment fragment, {
    List<String> chips = const [],
    DateTime? chipsFetchedAt,
  }) async {
    final key = dayKeyFor(fragment.createdAt);
    var sheet = sheetFor(key);
    if (sheet == null) {
      sheet = DaySheet(dayKey: key);
      sheets.add(sheet);
      sheets.sort((a, b) => b.dayKey.compareTo(a.dayKey));
    }
    sheet.fragments.add(fragment);
    sheet.fragments.sort((a, b) => a.createdAt.compareTo(b.createdAt));
    if (sheet.contextChips.isEmpty && chips.isNotEmpty) {
      sheet.contextChips.addAll(chips);
      sheet.chipsFetchedAt = chipsFetchedAt ?? fragment.createdAt;
    }
    await save();
    return sheet;
  }
}
