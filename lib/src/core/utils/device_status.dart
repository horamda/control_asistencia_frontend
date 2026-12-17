import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class DailyDeviceStatus {
  final _storage = const FlutterSecureStorage();
  String? _sent;

  Future<void> sendOnce(
    int employee,
    Future<bool> Function(Map<String, dynamic>) send, {
    DateTime Function()? clock,
    Future<Map<String, dynamic>> Function() read = readDeviceStatus,
  }) async {
    final day = (clock ?? DateTime.now)().toIso8601String().split('T').first;
    final key = 'device_report_day_$employee';
    if (_sent == '$key:$day') return;
    if (await _storage.read(key: key) != day) {
      final data = await read();
      if (data.isEmpty || !await send(data)) return;
      _sent = '$key:$day';
      await _storage.write(key: key, value: day);
    }
    _sent = '$key:$day';
  }
}

Future<Map<String, dynamic>> readDeviceStatus() async {
  final data = <String, dynamic>{};
  Future<void> collect(String key, Future<Object?> Function() read) async {
    try {
      final value = await read().timeout(const Duration(seconds: 4));
      if (value != null) data[key] = value;
    } catch (_) {
      // Un sensor no disponible no invalida los demás.
    }
  }

  await Future.wait([
    collect('bateria_pct', () async {
      final level = await Battery().batteryLevel;
      return level >= 0 && level <= 100 ? level : null;
    }),
    collect('estado_carga', () async {
      final state = await Battery().batteryState;
      return state == BatteryState.unknown ? null : state.name;
    }),
    collect('wifi', () async {
      final networks = await Connectivity().checkConnectivity();
      if (networks.contains(ConnectivityResult.wifi)) return true;
      if (networks.contains(ConnectivityResult.mobile) ||
          networks.contains(ConnectivityResult.ethernet)) {
        return false;
      }
      return null;
    }),
  ]);
  return data;
}
