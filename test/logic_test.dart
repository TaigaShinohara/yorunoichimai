import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:yorunoichimai/core/day_boundary.dart';
import 'package:yorunoichimai/core/metrics.dart';
import 'package:yorunoichimai/core/night_mode.dart';
import 'package:yorunoichimai/core/source_match.dart';
import 'package:yorunoichimai/core/text_formatter.dart';
import 'package:yorunoichimai/data/journal.dart';
import 'package:yorunoichimai/data/weather.dart';

/// 整えた各文について、光らせる元の言葉。
List<String?> sources(String raw) {
  final body = correctText(raw);
  return [
    for (var i = 0; i < splitSentences(body).length; i++)
      switch (sourceRange(raw, body, i)) {
        final r? => raw.substring(r.start, r.end),
        null => null,
      },
  ];
}

void main() {
  group('補正（言い淀み除去）', () {
    test('言い淀み単独の節だけ落ちる', () {
      expect(
        correctText('えーと、今日は買い物に行った。あのー、楽しかった。'),
        '今日は買い物に行った。楽しかった。',
      );
    });

    test('文頭の言い淀みも落ちる', () {
      expect(correctText('えっと、明日は休みだ。'), '明日は休みだ。');
    });

    test('安全条件：数値・日付は変更しない', () {
      const raw = '会議は3時からで、費用は1500円だった。あの資料は使わなかった。';
      expect(correctText(raw), raw);
    });

    test('安全条件：否定を含む文はそのまま', () {
      const raw = '今日は行かないことにした。眠くない。';
      expect(correctText(raw), raw);
    });

    test('意味のある「あの」「その」は消えない', () {
      const raw = 'あの店でその本を買った。';
      expect(correctText(raw), raw);
    });
  });

  group('抽出型要約', () {
    test('最大3行で、すべて原文の文そのもの', () {
      const text = '朝起きた。買い物に行った。料理を作った。映画を見た。本を読んだ。';
      final lines = extractSummary(text);
      expect(lines.length, 3);
      final sentences = splitSentences(text);
      for (final line in lines) {
        expect(sentences[line.sentenceIndex], line.text);
      }
      // 最初の文は必ず入る
      expect(lines.first.sentenceIndex, 0);
    });

    test('3文以下なら全部返す', () {
      final lines = extractSummary('一文目。二文目。');
      expect(lines.length, 2);
    });

    test('タイトルは最初の文から20字まで', () {
      expect(makeTitle('今日はとても良い天気で散歩に行った。次。'), '今日はとても良い天気で散歩に行った');
      expect(makeTitle('${'あ' * 25}。次。').length, 20);
      expect(makeTitle('短い。次。'), '短い');
    });
  });

  group('日付境界（6:00区切り）', () {
    test('深夜0:30は前日分', () {
      expect(dayKeyFor(DateTime(2026, 12, 4, 0, 30)), '2026-12-03');
    });

    test('5:59は前日分、6:00は当日分', () {
      expect(dayKeyFor(DateTime(2026, 12, 4, 5, 59)), '2026-12-03');
      expect(dayKeyFor(DateTime(2026, 12, 4, 6, 0)), '2026-12-04');
    });

    test('21:00は当日分', () {
      expect(dayKeyFor(DateTime(2026, 12, 3, 21, 0)), '2026-12-03');
    });
  });

  group('夜仕様の状態評価', () {
    test('夜の時間帯＋充電中で発動', () {
      expect(
        evaluateNightMode(now: DateTime(2026, 12, 3, 23, 0), isCharging: true),
        isTrue,
      );
    });

    test('21時前に充電を始めても、21時を跨げば発動する（状態評価）', () {
      // 開始イベントではなく「いま充電中か」で見るので、評価時点で充電中なら発動。
      expect(
        evaluateNightMode(now: DateTime(2026, 12, 3, 21, 30), isCharging: true),
        isTrue,
      );
      expect(
        evaluateNightMode(now: DateTime(2026, 12, 3, 20, 30), isCharging: true),
        isFalse,
      );
    });

    test('昼は充電中でも集中モードでも発動しない', () {
      expect(
        evaluateNightMode(now: DateTime(2026, 12, 3, 14, 0), isCharging: true),
        isFalse,
      );
      expect(
        evaluateNightMode(
          now: DateTime(2026, 12, 3, 14, 0),
          isCharging: false,
          focusModeOn: true,
        ),
        isFalse,
      );
    });

    test('夜は集中モードでも発動する', () {
      expect(
        evaluateNightMode(
          now: DateTime(2026, 12, 3, 22, 0),
          isCharging: false,
          focusModeOn: true,
        ),
        isTrue,
      );
    });

    test('充電状態が取れない端末では、夜の時間帯だけで自動発動する（I-04 代替規定）', () {
      expect(
        evaluateNightMode(now: DateTime(2026, 12, 3, 23, 0), isCharging: null),
        isTrue,
      );
      // 昼は充電状態が取れなくても発動しない
      expect(
        evaluateNightMode(now: DateTime(2026, 12, 3, 14, 0), isCharging: null),
        isFalse,
      );
      expect(
        evaluateNightMode(
          now: DateTime(2026, 12, 3, 23, 0),
          isCharging: null,
          manualOverride: true,
          manualSetAt: DateTime(2026, 12, 3, 22, 0),
        ),
        isTrue,
      );
    });

    test('手動切替は翌6:00でリセットされる', () {
      final setAt = DateTime(2026, 12, 3, 22, 0);
      // その夜の間は有効
      expect(
        evaluateNightMode(
          now: DateTime(2026, 12, 4, 2, 0),
          isCharging: false,
          manualOverride: true,
          manualSetAt: setAt,
        ),
        isTrue,
      );
      // 翌朝6:00を過ぎたら自動判定に戻る（昼なので false）
      expect(
        evaluateNightMode(
          now: DateTime(2026, 12, 4, 7, 0),
          isCharging: false,
          manualOverride: true,
          manualSetAt: setAt,
        ),
        isFalse,
      );
      // 手動で昼仕様に戻した夜は、充電中でも夜仕様にならない
      expect(
        evaluateNightMode(
          now: DateTime(2026, 12, 3, 23, 30),
          isCharging: true,
          manualOverride: false,
          manualSetAt: setAt,
        ),
        isFalse,
      );
    });
  });

  group('完走率カウンタ', () {
    test('開始10秒以内のキャンセルは分母から除く', () {
      final m = CompletionMetrics();
      m.recordStart(quick: false);
      m.recordCancel(quick: false, elapsed: const Duration(seconds: 5));
      expect(m.mainStarts, 0);
      expect(m.mainRate, isNull);
    });

    test('10秒以上話してからのキャンセルは未完走として残る', () {
      final m = CompletionMetrics();
      m.recordStart(quick: false);
      m.recordCancel(quick: false, elapsed: const Duration(seconds: 30));
      expect(m.mainStarts, 1);
      expect(m.mainSaved, 0);
      expect(m.mainRate, 0.0);
    });

    test('保存で完走になる／ソワソワ分は別枠', () {
      final m = CompletionMetrics();
      m.recordStart(quick: false);
      m.recordSaved(quick: false);
      m.recordStart(quick: true);
      expect(m.mainRate, 1.0);
      expect(m.quickStarts, 1);
      expect(m.quickSaved, 0);
    });

    test('JSON往復', () {
      final m = CompletionMetrics(mainStarts: 4, mainSaved: 3, quickStarts: 2, quickSaved: 1);
      final restored = CompletionMetrics.fromJson(m.toJson());
      expect(restored.mainRate, 0.75);
      expect(restored.quickRate, 0.5);
    });
  });

  group('ジャーナルストア（統合ルール）', () {
    late Directory tmp;
    late JournalStore store;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('yoruno-test-');
      store = JournalStore(File('${tmp.path}/journal.json'));
    });

    tearDown(() async {
      await tmp.delete(recursive: true);
    });

    Fragment frag(String id, DateTime at, String text) => Fragment(
          id: id,
          createdAt: at,
          source: FragmentSource.voice,
          rawText: text,
        );

    test('同日の断片は時刻順に1枚へ統合される', () async {
      await store.addFragment(frag('b', DateTime(2026, 12, 3, 22, 0), '夜の話。'));
      await store.addFragment(frag('a', DateTime(2026, 12, 3, 15, 0), '昼の話。'));
      expect(store.sheets.length, 1);
      final sheet = store.sheets.first;
      expect(sheet.fragments.map((f) => f.id), ['a', 'b']);
    });

    test('深夜0:30の断片は前日の1枚に入る', () async {
      await store.addFragment(frag('n', DateTime(2026, 12, 4, 0, 30), '深夜の話。'));
      expect(store.sheets.single.dayKey, '2026-12-03');
    });

    test('保存後の追記で同じ1枚が更新される（2枚は作らない）', () async {
      await store.addFragment(frag('1', DateTime(2026, 12, 3, 21, 30), '一回目。'));
      await store.addFragment(frag('2', DateTime(2026, 12, 3, 23, 45), '思い出した話。'));
      expect(store.sheets.length, 1);
      expect(store.sheets.single.fragments.length, 2);
    });

    test('文脈チップはその日の最初の取得を正として固定される（U3-12）', () async {
      await store.addFragment(frag('1', DateTime(2026, 12, 3, 21, 0), '話。'),
          chips: const ['晴れ']);
      // 追記時の取得は足されない（同日に「晴れ」と「雨」が混在しない）。
      await store.addFragment(frag('2', DateTime(2026, 12, 3, 22, 0), '話2。'),
          chips: const ['雨', '気圧 1010 hPa']);
      expect(store.sheets.single.contextChips, ['晴れ']);
      expect(store.sheets.single.chipsFetchedAt, DateTime(2026, 12, 3, 21, 0));
    });

    test('保存と読み戻しで原文が残る（最低保証）', () async {
      await store.addFragment(frag('1', DateTime(2026, 12, 3, 21, 0), '原文のテスト。'));
      final restored = JournalStore(File('${tmp.path}/journal.json'));
      await restored.load();
      expect(restored.sheets.single.fragments.single.rawText, '原文のテスト。');
    });

    test('シートの要約は出所（断片ID）を持つ', () async {
      await store.addFragment(
          frag('x', DateTime(2026, 12, 3, 21, 0), '一文目です。二文目です。三文目です。四文目です。'));
      final lines = store.sheets.single.summaryLines();
      expect(lines.length, 3);
      expect(lines.every((l) => l.fragmentId == 'x'), isTrue);
    });
  });

  group('原文の正本化（I-01）', () {
    test('編集しても原文は上書きされず、編集後の文は別フィールドに残る', () {
      final f = Fragment(
        id: 'e',
        createdAt: DateTime(2026, 12, 3, 22, 0),
        source: FragmentSource.voice,
        rawText: 'えーと、今日は買い物に行った。',
        editedText: '今日は買い物へ行った。',
      );
      expect(f.rawText, 'えーと、今日は買い物に行った。');
      expect(f.correctedText, '今日は買い物に行った。');
      expect(f.editedText, '今日は買い物へ行った。');
      expect(f.bodyText, '今日は買い物へ行った。');
    });

    test('未編集なら本文は整えた文になる', () {
      final f = Fragment(
        id: 'u',
        createdAt: DateTime(2026, 12, 3, 22, 0),
        source: FragmentSource.quiet,
        rawText: 'あのー、静かに書いた。',
      );
      expect(f.editedText, isNull);
      expect(f.bodyText, '静かに書いた。');
    });

    test('JSON往復で原文と編集後の文が両方残る', () {
      final f = Fragment(
        id: 'j',
        createdAt: DateTime(2026, 12, 3, 22, 0),
        source: FragmentSource.voice,
        rawText: '原文のまま。',
        editedText: '直した文。',
      );
      final restored = Fragment.fromJson(f.toJson());
      expect(restored.rawText, '原文のまま。');
      expect(restored.editedText, '直した文。');
      expect(restored.bodyText, '直した文。');
    });

    test('旧データ（editedTextなし）も読み戻せる', () {
      final restored = Fragment.fromJson({
        'id': 'old',
        'createdAt': '2026-12-03T22:00:00.000',
        'source': 'voice',
        'rawText': '昔の原文。',
        'correctedText': '昔の原文。',
      });
      expect(restored.rawText, '昔の原文。');
      expect(restored.editedText, isNull);
    });

    test('整えた文から、元の言葉の場所が分かる', () {
      expect(sources('えーと、買い物に行った。あのー、料理を作った。映画を見た。'),
          ['えーと、買い物に行った。', 'あのー、料理を作った。', '映画を見た。']);
    });

    group('N-02 「。。」を含む原文の出所照合', () {
      test('補正で「。。」が文を潰さない（2文のまま残る）', () {
        expect(
          correctText('今日は買い物に行った。。明日も頑張る。'),
          '今日は買い物に行った。明日も頑張る。',
        );
      });

      test('「。」だけの空文を飛ばして、正しい元の文を指す', () {
        expect(sources('今日は買い物に行った。。明日も頑張る。'),
            ['今日は買い物に行った。。', '明日も頑張る。']);
      });

      test('文頭・文末の「。。」でも、整えた文と元の文がそろう', () {
        for (final raw in [
          '。。今日は買い物。',
          '今日は買い物に行った。。',
          'あ。。い。',
          'えーと。。今日は買い物に行った。',
          'すごい！！今日は楽しかった。',
        ]) {
          final corrected = splitSentences(correctText(raw));
          final from = sources(raw);
          expect(from.length, corrected.length, reason: raw);
          for (var i = 0; i < from.length; i++) {
            expect(correctText(from[i]!), startsWith(corrected[i]), reason: raw);
          }
        }
      });
    });
  });

  group('天気チップ', () {
    test('weather_code のラベル', () {
      expect(weatherLabel(0), '晴れ');
      expect(weatherLabel(3), 'くもり');
      expect(weatherLabel(61), '雨');
      expect(weatherLabel(999), isNull);
    });

    test('取得失敗時は空（0件で成立・欠落表示なし）', () async {
      final service = WeatherService(
        client: MockClient((_) async => http.Response('error', 500)),
      );
      expect(await service.fetchChips(), isEmpty);
    });

    test('取得できたら天気と気圧のチップ（出典つき I-08）', () async {
      final service = WeatherService(
        client: MockClient((_) async => http.Response(
              '{"current":{"weather_code":0,"surface_pressure":1013.2}}',
              200,
            )),
      );
      expect(await service.fetchChips(), ['晴れ', '気圧 1013 hPa', '出典：Open-Meteo']);
    });
  });
}
