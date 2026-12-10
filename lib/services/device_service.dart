import 'package:flutter/services.dart';

/// 端末の状態（充電中かどうか）をネイティブから読む小さな橋渡し。
/// 取れない環境では null を返し、夜仕様は時刻＋手動切替で成立させる。
class DeviceService {
  const DeviceService();

  static const _channel = MethodChannel('yorunoichimai/device');

  Future<bool?> isCharging() async {
    try {
      return await _channel.invokeMethod<bool>('isCharging');
    } catch (_) {
      return null;
    }
  }
}
