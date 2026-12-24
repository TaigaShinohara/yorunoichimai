import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'app_state.dart';
import 'core/day_boundary.dart';
import 'data/journal.dart';
import 'data/weather.dart';
import 'services/audio_service.dart';
import 'services/speech_service.dart';
import 'ui/kami_to_akari.dart';
import 'ui/onboarding_screen.dart';
import 'ui/review_screen.dart';
import 'ui/sheet_screen.dart';
import 'ui/today_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 同梱した書体のライセンス（OFL）を、アプリのライセンス一覧へ載せる。
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(
      const ['Klee One'],
      await rootBundle.loadString('assets/fonts/KleeOne-OFL.txt'),
    );
  });
  final dir = await getApplicationDocumentsDirectory();
  final store = JournalStore(File('${dir.path}/journal.json'));
  await store.load();
  final state = AppState(
    store: store,
    speech: PluginSpeechService(),
    weather: WeatherService(),
    // 音声ファイルの置き場（U3-06）。録音はこの下の audio/ に残す。
    audioDirectoryPath: canKeepVoice ? dir.path : null,
  );
  runApp(YorunoApp(state: state));
  // 夜仕様の再評価：開いたまま充電を始めた／21時を跨いだ場合にも
  // 状態を評価し直すため、1分ごとに充電状態を読み直す（I-04）。
  // 復帰時の再評価は HomeShell のライフサイクル監視が担う。
  Timer.periodic(const Duration(minutes: 1), (_) {
    state.refreshDevice();
  });
}

/// よるの1まい。画面は3つだけ：今日／今日の1枚／振り返り。
class YorunoApp extends StatelessWidget {
  const YorunoApp({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        final night = state.isNight();
        return MaterialApp(
          title: 'よるの1まい',
          debugShowCheckedModeBanner: false,
          // 読み上げや貼り付けメニューなど、Flutter 側の文言も日本語にする。
          locale: const Locale('ja'),
          supportedLocales: const [Locale('ja')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          theme: buildKamiToAkariTheme(night: night),
          home: _Entrance(state: state),
        );
      },
    );
  }
}

/// はじめて開いた人には案内を、それ以外は本体を出す。
class _Entrance extends StatelessWidget {
  const _Entrance({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        child: state.store.onboarding.done
            ? HomeShell(state: state)
            : OnboardingScreen(state: state),
      ),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.state});

  final AppState state;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  int _tab = 0;
  String? _sheetDayKey;

  /// 「今日」を開いた回数。押し直しと、アプリを開き直したときに増やす。
  int _todayVisit = 0;
  bool _wasHidden = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    if (lifecycle == AppLifecycleState.hidden) _wasHidden = true;
    // アプリ復帰時にも充電状態を読み直して夜仕様を再評価する（I-04）。
    if (lifecycle == AppLifecycleState.resumed) {
      widget.state.refreshDevice();
      // 通知を見ただけ（inactive）では戻さない。いったん閉じて開いたときだけ。
      if (_wasHidden) {
        _wasHidden = false;
        setState(() => _todayVisit++);
      }
    }
  }

  void _openSheet(String dayKey) {
    setState(() {
      _sheetDayKey = dayKey;
      _tab = 1;
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final todayKey = dayKeyFor(state.clock());
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        final night = state.isNight();
        // 夜仕様の間は「振り返り」を出さない（導線を録音に絞る。I-03）。
        final tabs = night ? const [0, 1] : const [0, 1, 2];
        final effectiveTab = tabs.contains(_tab) ? _tab : 0;
        // 上の帯は置かない。時計などの文字色だけ、地の明るさに合わせる。
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: night ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
          child: Scaffold(
          // 地は和紙（夜は夜の紙）。紙目は内容の下にごく薄く敷く。
          body: Stack(
            children: [
              Positioned.fill(
                child: CustomPaint(painter: PaperGrainPainter(night: night)),
              ),
              SafeArea(
                bottom: false,
                child: IndexedStack(
                  index: effectiveTab,
                  children: [
                    TodayScreen(
                      state: state,
                      onOpenSheet: _openSheet,
                      visit: _todayVisit,
                    ),
                    SheetScreen(state: state, dayKey: _sheetDayKey ?? todayKey),
                    ReviewScreen(sheets: state.store.sheets, now: state.clock(), state: state),
                  ],
                ),
              ),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: tabs.indexOf(effectiveTab),
            onDestinationSelected: (i) => setState(() {
              _tab = tabs[i];
              // 「今日の1枚」タブを開いたら、表示は「今日」を既定に戻す
              // （U3-10：昨日の1枚を見た後もタブの表示が昨日のままに
              // ならないように。他日は1枚自身の日付表示で明示される）。
              if (_tab == 1) _sheetDayKey = null;
              if (_tab == 0) _todayVisit++;
            }),
            destinations: [
              for (final t in tabs)
                if (t == 0)
                  const NavigationDestination(icon: Icon(Icons.mic_none), selectedIcon: Icon(Icons.mic), label: '今日')
                else if (t == 1)
                  const NavigationDestination(icon: Icon(Icons.article_outlined), selectedIcon: Icon(Icons.article), label: '今日の1枚')
                else
                  const NavigationDestination(icon: Icon(Icons.calendar_today_outlined), selectedIcon: Icon(Icons.calendar_today), label: '振り返り'),
            ],
          ),
          ),
        );
      },
    );
  }
}
