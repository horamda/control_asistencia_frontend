import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

class DeviceStatusPage extends StatefulWidget {
  const DeviceStatusPage({super.key});

  @override
  State<DeviceStatusPage> createState() => _DeviceStatusPageState();
}

class _DeviceStatusPageState extends State<DeviceStatusPage> {
  late Future<List<String>> _data = _read();

  Future<String> _field(Future<String> Function() read) async {
    try {
      return await read().timeout(const Duration(seconds: 4));
    } catch (_) {
      return 'No disponible';
    }
  }

  Future<List<String>> _read() => Future.wait([
    _field(() async {
      final app = await PackageInfo.fromPlatform();
      return app.buildNumber.isEmpty
          ? app.version
          : '${app.version} · Build ${app.buildNumber}';
    }),
    _field(() async {
      final device = await DeviceInfoPlugin().deviceInfo;
      if (device is AndroidDeviceInfo) {
        return '${device.brand} ${device.model} · Android ${device.version.release}';
      }
      if (device is IosDeviceInfo) {
        return '${device.utsname.machine} · ${device.systemName} ${device.systemVersion}';
      }
      return 'No disponible';
    }),
    _field(() async {
      final level = await Battery().batteryLevel;
      return level >= 0 && level <= 100 ? '$level %' : 'No disponible';
    }),
    _field(
      () async => switch (await Battery().batteryState) {
        BatteryState.charging => 'Cargando',
        BatteryState.full => 'Carga completa',
        BatteryState.discharging => 'En uso, sin cargar',
        BatteryState.connectedNotCharging => 'Conectado, sin cargar',
        _ => 'No disponible',
      },
    ),
    _field(() async {
      final networks = await Connectivity().checkConnectivity();
      if (networks.contains(ConnectivityResult.wifi)) return 'Conectado';
      if (networks.contains(ConnectivityResult.mobile)) {
        return 'Sin Wi-Fi · Datos móviles';
      }
      if (networks.contains(ConnectivityResult.none)) {
        return 'Sin conexión de red';
      }
      return 'No se pudo determinar';
    }),
  ]);

  @override
  Widget build(BuildContext context) {
    const fields = [
      (Icons.info_outline, 'Versión de FichaYa'),
      (Icons.smartphone, 'Modelo y sistema'),
      (Icons.battery_std, 'Batería'),
      (Icons.power, 'Estado de carga'),
      (Icons.wifi, 'Wi-Fi'),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('Mi dispositivo')),
      body: SafeArea(
        child: FutureBuilder<List<String>>(
          future: _data,
          builder: (context, snapshot) {
            final loading = snapshot.connectionState != ConnectionState.done;
            return ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (loading) const LinearProgressIndicator(),
                for (final (index, field) in fields.indexed)
                  ListTile(
                    leading: Icon(field.$1),
                    title: Text(field.$2),
                    subtitle: Text(snapshot.data?[index] ?? 'Consultando…'),
                  ),
                OutlinedButton.icon(
                  onPressed: loading
                      ? null
                      : () => setState(() {
                          _data = _read();
                        }),
                  icon: const Icon(Icons.refresh),
                  label: const Text('Actualizar'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
