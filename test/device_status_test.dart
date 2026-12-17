import 'package:ficharqr/src/presentation/attendance/device_status_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  testWidgets('Muestra el build aunque falten sensores y permite actualizar', (
    tester,
  ) async {
    PackageInfo.setMockInitialValues(
      appName: 'FichaYa',
      packageName: 'test',
      version: '1.26.0',
      buildNumber: '35',
      buildSignature: '',
    );
    await tester.pumpWidget(const MaterialApp(home: DeviceStatusPage()));
    await tester.pumpAndSettle();
    expect(find.text('1.26.0 · Build 35'), findsOneWidget);
    expect(find.text('No disponible'), findsWidgets);
    await tester.tap(find.text('Actualizar'));
    await tester.pumpAndSettle();
    expect(find.text('1.26.0 · Build 35'), findsOneWidget);
  });
}
