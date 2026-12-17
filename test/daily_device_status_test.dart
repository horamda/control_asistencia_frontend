import 'package:ficharqr/src/core/utils/device_status.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Reintenta fallos y omite lecturas y envíos al reabrir el mismo día',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      var reads = 0;
      var sends = 0;
      Future<void> run(int day, int employee) => DailyDeviceStatus().sendOnce(
        employee,
        (_) async => ++sends > 1,
        clock: () => DateTime(2026, 12, day),
        read: () async => {'bateria_pct': ++reads},
      );
      await run(17, 1);
      await run(17, 1);
      await run(17, 1);
      expect([reads, sends], [2, 2]);
      await run(17, 2);
      await run(18, 1);
      expect([reads, sends], [4, 4]);
    },
  );
}
