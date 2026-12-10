import 'dart:convert';

import 'package:http/http.dart' as http;

/// 天気・気圧の文脈チップ取得（Open-Meteo、APIキー不要）。
/// 失敗したら空リストを返す＝チップ0件で「1枚」は成立し、欠落表示はしない。
class WeatherService {
  WeatherService({http.Client? client, this.latitude = 34.6937, this.longitude = 135.5023})
      : _client = client ?? http.Client();

  final http.Client _client;

  /// 観測地点。既定は大阪市付近。個人設定（U3-07）から差し替えられる。
  /// 位置情報権限は取らない（候補から選ぶ方式）。
  double latitude;
  double longitude;

  Future<List<String>> fetchChips() async {
    try {
      final uri = Uri.parse(
        'https://api.open-meteo.com/v1/forecast'
        '?latitude=$latitude&longitude=$longitude'
        '&current=weather_code,surface_pressure',
      );
      final response = await _client.get(uri).timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return const [];
      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      final current = decoded['current'] as Map<String, dynamic>?;
      if (current == null) return const [];
      final chips = <String>[];
      final code = (current['weather_code'] as num?)?.toInt();
      final label = code == null ? null : weatherLabel(code);
      if (label != null) chips.add(label);
      final pressure = (current['surface_pressure'] as num?)?.round();
      if (pressure != null) chips.add('気圧 $pressure hPa');
      // 柱3の成立条件：出典が分かる形で添える（I-08）。
      if (chips.isNotEmpty) chips.add('出典：Open-Meteo');
      return chips;
    } catch (_) {
      return const [];
    }
  }
}

/// Open-Meteo の weather_code を短い日本語にする。
String? weatherLabel(int code) {
  if (code == 0) return '晴れ';
  if (code == 1 || code == 2) return '晴れ時々くもり';
  if (code == 3) return 'くもり';
  if (code == 45 || code == 48) return '霧';
  if (code >= 51 && code <= 57) return '霧雨';
  if (code >= 61 && code <= 67) return '雨';
  if (code >= 71 && code <= 77) return '雪';
  if (code >= 80 && code <= 82) return 'にわか雨';
  if (code == 85 || code == 86) return '雪';
  if (code >= 95 && code <= 99) return '雷雨';
  return null;
}
