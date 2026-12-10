import 'package:flutter/material.dart';
// プラグイン側にも同名クラス（OnDeviceAiBackend）があるため隠す。
// ここで使うのは OnDeviceAiGenerationException だけ。
import 'package:flutter_device_ai/flutter_device_ai.dart'
    hide OnDeviceAiBackend;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:yorunoichimai/app_state.dart';
import 'package:yorunoichimai/core/ai_format_gate.dart';
import 'package:yorunoichimai/core/text_formatter.dart';
import 'package:yorunoichimai/core/text_pipeline.dart';
import 'package:yorunoichimai/data/journal.dart';
import 'package:yorunoichimai/data/weather.dart';
import 'package:yorunoichimai/services/on_device_ai.dart';
import 'package:yorunoichimai/services/speech_service.dart';
import 'package:yorunoichimai/ui/review_screen.dart';

/// FakeOnDeviceClient は lib/services/on_device_ai.dart 側の定義を使う
/// （ホリホリの FakeOnDeviceClient が見本。画面テストと共用）。
OnDeviceAiBackend backendWith(FakeOnDeviceClient client) {
  return OnDeviceAiBackend(
    client: client,
    generationRetryDelay: Duration.zero,
  );
}

void main() {
  group('状態機械とリトライ', () {
    test('available：整形が通り、JSONから文を取り出す', () async {
      final client = FakeOnDeviceClient(responses: [
        '{"text": "今日は買い物に行った。"}',
      ]);
      final backend = backendWith(client);
      final text = await backend.generateFormattedText('今日は買い物に行った');
      expect(text, '今日は買い物に行った。');
      expect(client.generateCalls, 1);
    });

    test('パース失敗→再生成で回復する（壊れたJSONの次に正常）', () async {
      final client = FakeOnDeviceClient(responses: [
        'これはJSONではありません',
        '{"text": "直った文。"}',
      ]);
      final backend = backendWith(client);
      final text = await backend.generateFormattedText('原文');
      expect(text, '直った文。');
      expect(client.generateCalls, 2);
    });

    test('パース全損は例外になり、生成は2回で止まる', () async {
      final client = FakeOnDeviceClient(responses: ['壊', '壊', '壊']);
      final backend = backendWith(client);
      await expectLater(
        backend.generateFormattedText('原文'),
        throwsA(isA<OnDeviceException>()),
      );
      expect(client.generateCalls, 2);
    });

    test('AICore初回失敗（生成例外）は1回だけ再試行して回復し、詳細が保全される', () async {
      final client = FakeOnDeviceClient(responses: [
        const OnDeviceAiGenerationException('AICore init failed'),
        '{"text": "回復した文。"}',
      ]);
      final backend = backendWith(client);
      final text = await backend.generateFormattedText('原文');
      expect(text, '回復した文。');
      expect(client.generateCalls, 2);
      expect(backend.lastGenerationErrorDetail, contains('GENERATION_FAILED'));
    });

    test('生成例外が2回続いたら伝播する', () async {
      final client = FakeOnDeviceClient(responses: [
        const OnDeviceAiGenerationException('fail 1'),
        const OnDeviceAiGenerationException('fail 2'),
        '{"text": "届かない文。"}',
      ]);
      final backend = backendWith(client);
      // 呼び出し側へは、ネイティブ例外を包んだ OnDeviceException として伝わる
      // （生の例外型・文面は外へ出さず、詳細は診断用に保全される）。
      await expectLater(
        backend.generateFormattedText('原文'),
        throwsA(isA<OnDeviceException>()),
      );
      expect(client.generateCalls, 2);
      expect(backend.lastGenerationErrorDetail, contains('GENERATION_FAILED'));
    });

    test('needsDownload：通常フローではDLせず例外。prepareModelでのみDLする', () async {
      final client = FakeOnDeviceClient(status: OnDeviceStatus.needsDownload);
      final backend = backendWith(client);
      await expectLater(
        backend.generateFormattedText('原文'),
        throwsA(isA<OnDeviceException>()),
      );
      expect(client.downloadCalls, 0);
      expect(client.generateCalls, 0);

      final check = await backend.prepareModel();
      expect(check.status, OnDeviceStatus.available);
      expect(client.downloadCalls, 1);
    });

    test('unavailable：生成を試さず例外になる', () async {
      final client = FakeOnDeviceClient(status: OnDeviceStatus.unavailable);
      final backend = backendWith(client);
      await expectLater(
        backend.generateFormattedText('原文'),
        throwsA(isA<OnDeviceException>()),
      );
      expect(client.generateCalls, 0);
    });

    test('checkFailed：probeで生成を試し、成功したら利用可へ昇格する', () async {
      final client = FakeOnDeviceClient(
        status: OnDeviceStatus.checkFailed,
        responses: ['{"text": "プローブ成功。"}'],
      );
      final backend = backendWith(client);
      final text = await backend.generateFormattedText('原文');
      expect(text, 'プローブ成功。');
      expect(backend.lastStatus, OnDeviceStatus.available);
    });

    test('diagnose：状態をそのまま返す', () async {
      final client = FakeOnDeviceClient(status: OnDeviceStatus.needsDownload);
      final backend = backendWith(client);
      final check = await backend.diagnose();
      expect(check.status, OnDeviceStatus.needsDownload);
    });
  });

  group('文番号選択のパース', () {
    test('範囲外・重複・負数を除き、元の順序で返す', () {
      final parsed = AiPrompts.parseSelection(
        '{"sentences": [2, 0, 9, -1, 2]}',
        sentenceCount: 4,
      );
      expect(parsed, [0, 2]);
    });

    test('コードフェンスつきでも拾える', () {
      final parsed = AiPrompts.parseSelection(
        '```json\n{"sentences": [1]}\n```',
        sentenceCount: 3,
      );
      expect(parsed, [1]);
    });

    test('使える番号がなければ null', () {
      expect(AiPrompts.parseSelection('{"sentences": []}', sentenceCount: 3), isNull);
      expect(AiPrompts.parseSelection('{"sentences": [7]}', sentenceCount: 3), isNull);
      expect(AiPrompts.parseSelection('JSONではない', sentenceCount: 3), isNull);
    });

    test('バックエンド経由の選択が通る', () async {
      final client = FakeOnDeviceClient(responses: [
        '{"sentences": [3, 1]}',
      ]);
      final backend = backendWith(client);
      final indices = await backend.generateSummarySelection(
        ['文0。', '文1。', '文2。', '文3。', '文4。'],
      );
      expect(indices, [1, 3]);
    });
  });

  group('検証ゲート', () {
    GateResult check(String original, String candidate) =>
        AiFormatGate.check(original: original, candidate: candidate);

    test('フィラー除去と句読点だけの整形は通る', () {
      final r = check(
        'えーと、今日は3時に田中さんと会った。明日は休む。',
        '今日は3時に田中さんと会った。明日は休む。',
      );
      expect(r.ok, isTrue);
    });

    test('改行の追加だけでも通る', () {
      final r = check(
        '今日は買い物に行った。明日は休みだ。',
        '今日は、買い物に行った。\n明日は休みだ。',
      );
      expect(r.ok, isTrue);
    });

    test('数値が変わったら不採用', () {
      final r = check('今日は3時に会った。', '今日は5時に会った。');
      expect(r.ok, isFalse);
      expect(r.reason, contains('数値'));
    });

    test('日付が変わったら不採用', () {
      final r = check('12月3日に行った。', '12月4日に行った。');
      expect(r.ok, isFalse);
    });

    test('金額が変わったら不採用', () {
      final r = check('本を500円で買った。', '本を800円で買った。');
      expect(r.ok, isFalse);
    });

    test('否定が消えたら不採用', () {
      final r = check('今日は行かなかった。', '今日は行った。');
      expect(r.ok, isFalse);
      expect(r.reason, contains('否定'));
    });

    test('カタカナの固有名詞が変わったら不採用', () {
      final r = check('マクドナルドで食べた。', 'モスバーガーで食べた。');
      expect(r.ok, isFalse);
    });

    test('文の数が変わったら不採用', () {
      final r = check(
        '今日は買い物に行った。明日は休みだ。',
        '今日は買い物に行った、明日は休みだ。',
      );
      expect(r.ok, isFalse);
      expect(r.reason, contains('文の数'));
    });

    test('全角数字と半角数字は同じ数値として扱う', () {
      final r = check('本を２冊買った。', '本を2冊買った。');
      expect(r.ok, isTrue);
    });
  });

  group('パイプライン（端末AI→ルール）', () {
    test('ゲートを通れば端末AIの文を採用し、経路が onDevice になる', () async {
      final client = FakeOnDeviceClient(responses: [
        '{"text": "今日は3時に買い物へ行った。"}',
      ]);
      final pipeline = TextPipeline(backend: backendWith(client));
      final outcome = await pipeline.format('えーと今日は3時に買い物へ行った');
      expect(outcome.usedAi, isTrue);
      expect(outcome.route, 'onDevice');
      expect(outcome.text, '今日は3時に買い物へ行った。');
    });

    test('ゲート不採用ならルール整形へ倒し、理由が残る', () async {
      final client = FakeOnDeviceClient(responses: [
        '{"text": "今日は5時に買い物へ行った。"}',
      ]);
      final pipeline = TextPipeline(backend: backendWith(client));
      const raw = '今日は3時に買い物へ行った。';
      final outcome = await pipeline.format(raw);
      expect(outcome.usedAi, isFalse);
      expect(outcome.route, 'rule');
      expect(outcome.text, correctText(raw));
      expect(outcome.detail, contains('検証ゲート不採用'));
    });

    test('端末AIが使えなければルール整形が最終形', () async {
      final client = FakeOnDeviceClient(status: OnDeviceStatus.unavailable);
      final pipeline = TextPipeline(backend: backendWith(client));
      const raw = 'えーと、今日は疲れた。';
      final outcome = await pipeline.format(raw);
      expect(outcome.route, 'rule');
      expect(outcome.text, correctText(raw));
    });

    test('要約選択：AIの番号を採用する', () async {
      final client = FakeOnDeviceClient(responses: [
        '{"sentences": [1, 3]}',
      ]);
      final pipeline = TextPipeline(backend: backendWith(client));
      final outcome = await pipeline.selectSummary(
        ['文0。', '文1。', '文2。', '文3。', '文4。'],
      );
      expect(outcome.route, 'onDevice');
      expect(outcome.indices, [1, 3]);
    });

    test('要約選択：失敗したら indices=null でルールへ倒す', () async {
      final client = FakeOnDeviceClient(status: OnDeviceStatus.unavailable);
      final pipeline = TextPipeline(backend: backendWith(client));
      final outcome = await pipeline.selectSummary(
        ['文0。', '文1。', '文2。', '文3。', '文4。'],
      );
      expect(outcome.route, 'rule');
      expect(outcome.indices, isNull);
      expect(outcome.detail, isNotNull);
    });
  });

  group('断片と1枚への反映', () {
    test('AI整形文が本文になり、JSON往復で保持される', () {
      final fragment = Fragment(
        id: 'f-1',
        createdAt: DateTime(2026, 12, 7, 22, 0),
        source: FragmentSource.voice,
        rawText: 'えーと今日は疲れた',
        aiFormattedText: '今日は疲れた。',
        aiSummaryIndices: const [0],
      );
      expect(fragment.bodyText, '今日は疲れた。');
      final restored = Fragment.fromJson(fragment.toJson());
      expect(restored.aiFormattedText, '今日は疲れた。');
      expect(restored.aiSummaryIndices, [0]);
      expect(restored.bodyText, '今日は疲れた。');
    });

    test('旧データ（AIフィールドなし）も読み込める', () {
      final restored = Fragment.fromJson({
        'id': 'f-old',
        'createdAt': '2026-12-03T22:00:00.000',
        'source': 'voice',
        'rawText': '今日は疲れた。',
        'correctedText': '今日は疲れた。',
        'editedText': null,
      });
      expect(restored.aiFormattedText, isNull);
      expect(restored.aiSummaryIndices, isNull);
      expect(restored.bodyText, '今日は疲れた。');
    });

    test('編集があればAI整形より編集が優先される', () {
      final fragment = Fragment(
        id: 'f-2',
        createdAt: DateTime(2026, 12, 7, 22, 0),
        source: FragmentSource.voice,
        rawText: '原文',
        editedText: '編集後の文。',
        aiFormattedText: 'AIの文。',
      );
      expect(fragment.bodyText, '編集後の文。');
    });

    test('1枚の要約はAIが選んだ文番号を優先する', () {
      final sheet = DaySheet(dayKey: '2026-12-07');
      sheet.fragments.add(Fragment(
        id: 'f-3',
        createdAt: DateTime(2026, 12, 7, 22, 0),
        source: FragmentSource.voice,
        rawText: '文0。文1。文2。文3。文4。',
        aiSummaryIndices: const [1, 3],
      ));
      final lines = sheet.summaryLines();
      expect(lines.map((l) => l.text).toList(), ['文1。', '文3。']);
    });

    test('編集された断片のAI選択は使わず、ルール抽出へ戻る', () {
      final sheet = DaySheet(dayKey: '2026-12-07');
      sheet.fragments.add(Fragment(
        id: 'f-4',
        createdAt: DateTime(2026, 12, 7, 22, 0),
        source: FragmentSource.voice,
        rawText: '文0。文1。文2。文3。文4。',
        editedText: '編集0。編集1。編集2。編集3。編集4。',
        aiSummaryIndices: const [1, 3],
      ));
      final lines = sheet.summaryLines();
      // ルール抽出は最初の文を必ず含む。
      expect(lines.first.text, '編集0。');
    });
  });

  testWidgets('振り返り画面の末尾に端末AIの診断節がある', (tester) async {
    final store = JournalStore.inMemory();
    final state = AppState(
      store: store,
      speech: FakeSpeechService(available: false),
      weather: WeatherService(
        client: MockClient((_) async => http.Response('error', 500)),
      ),
      clock: () => DateTime(2026, 12, 7, 22, 0),
      onDevice: backendWith(FakeOnDeviceClient()),
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ReviewScreen(
          sheets: store.sheets,
          now: DateTime(2026, 12, 7, 22, 0),
          state: state,
        ),
      ),
    ));
    await tester.pump();
    expect(find.text('端末AI'), findsOneWidget);
    expect(find.byKey(const ValueKey('ai-diagnose-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('ai-prepare-button')), findsOneWidget);
    expect(find.byKey(const ValueKey('ai-verify-button')), findsOneWidget);

    // 状態を確認 → フェイクの available が文面に出る（生エラーは出ない）。
    await tester.tap(find.byKey(const ValueKey('ai-diagnose-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ai-message')), findsOneWidget);
    expect(find.text('使えます'), findsOneWidget);
  });
}
