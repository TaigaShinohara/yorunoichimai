import 'package:flutter_test/flutter_test.dart';
import 'package:yorunoichimai/core/ai_format_gate.dart';
import 'package:yorunoichimai/core/source_match.dart';
import 'package:yorunoichimai/core/text_formatter.dart';

/// 句読点の無い話し言葉を整えることと、話していない言葉を足さないこと。
void main() {
  group('句読点の無い話し言葉', () {
    test('言い淀みが落ち、文の終わりで分かれる', () {
      const raw = 'えーと今日は朝から雨が降っていて会社に行くのが大変だった'
          'それから午後は会議が三つもあって疲れたでも夜ごはんのカレーがおいしかった';
      final text = correctText(raw);
      expect(splitSentences(text), [
        '今日は朝から雨が降っていて会社に行くのが大変だった。',
        'それから午後は会議が三つもあって疲れた。',
        'でも夜ごはんのカレーがおいしかった。',
      ]);
      expect(makeTitle(text), '今日は朝から雨が降っていて');
    });

    test('丁寧な話し方でも分かれる', () {
      expect(
        splitSentences(correctText(
            '今日は仕事が忙しかったですお昼は同僚とラーメンを食べましたまだ本は読んでいません')),
        ['今日は仕事が忙しかったです。', 'お昼は同僚とラーメンを食べました。', 'まだ本は読んでいません。'],
      );
    });

    test('改行だけで分けて書いた文は、つながらない', () {
      expect(splitSentences(correctText('今日は寒い\n疲れた')), ['今日は寒い', '疲れた']);
    });

    // 切ると意味が変わる、または言葉が割れるもの。
    for (final raw in const [
      '行かないでもいいと言われたからやっぱり家でゆっくりすることにした',
      '言わないでもらったのに結局知られてしまって何をするでもなく過ごした',
      'ますだくんとですねずみを見に行きましてとても楽しかったですねと話した',
      '駅ですごく混んでいて電話ですぐに連絡して家でした宿題を忘れて困った',
      '待ちに待った今日は朝から晴れていて公園ですれ違った人も笑っていた',
      'お茶を冷ましたあとゆっくり飲んで家ですませた用事のことを思い出した',
      'うーんと伸びをしてから起きたらもう十時を過ぎていてびっくりした',
    ]) {
      test('そのまま残す：$raw', () => expect(correctText(raw), raw));
    }

    test('整えても、言い淀み以外の言葉は1字も変わらない', () {
      const raw = 'あの今日は田中さんに会ったんだけどすごく元気そうで安心した'
          'そして明日は休みだからゆっくりしたいと思いますおやすみなさい';
      final text = correctText(raw);
      expect(text.replaceAll(RegExp('[、。]'), ''), raw.substring(2));
      expect(AiFormatGate.check(original: raw, candidate: text).ok, isTrue);
    });
  });

  group('話していない言葉を通さない', () {
    const raw = 'えーと今日は雨で疲れたでもカレーがおいしかった';
    bool ok(String candidate) =>
        AiFormatGate.check(original: raw, candidate: candidate).ok;

    test('言い淀みを抜いて句読点を打つだけなら通り、文も分けられる', () {
      expect(ok('今日は雨で疲れた。でも、カレーがおいしかった。'), isTrue);
    });

    for (final (what, candidate) in const [
      ('足した言葉', '今日は雨でとても疲れた。でもカレーがおいしかった。'),
      ('足した文', '今日は雨で疲れた。でもカレーがおいしかった。よい一日だった。'),
      ('言い換え', '今日は雨でくたびれた。でもカレーがおいしかった。'),
      ('丁寧にした語尾', '今日は雨で疲れました。でもカレーがおいしかった。'),
      ('消えた言葉', '今日は疲れた。でもカレーがおいしかった。'),
      ('入れ替え', 'カレーがおいしかった。でも今日は雨で疲れた。'),
      ('足した「！」', '今日は雨で疲れた。でもカレーがおいしかった！'),
    ]) {
      test('$whatは不採用', () => expect(ok(candidate), isFalse));
    }

    test('意味のある「あの」は消させない', () {
      expect(
        AiFormatGate.check(original: 'あの店に行った。', candidate: '店に行った。').ok,
        isFalse,
      );
    });
  });

  test('以前の版が言い換えた文では、場所を当てずっぽうで示さない', () {
    expect(sourceRange('買い物に行った。寝た。', '買い物へ行った。寝た。', 0), isNull);
    expect(sourceRange('買い物に行った。寝た。', '買い物へ行った。寝た。', 1),
        (start: 8, end: 11));
  });
}
