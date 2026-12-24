import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ficharqr/src/core/network/mobile_api_client.dart';
import 'package:ficharqr/src/core/reuniones/notifications_navigation.dart';
import 'package:ficharqr/src/core/reuniones/push_service.dart';
import 'package:ficharqr/src/presentation/attendance/mis_tareas_page.dart';

void main() {
  test('resúmenes y recordatorios conservan rutas restringidas', () {
    expect(pushTypes, contains('tareas_recordatorio'));
    for (final route in ['/tareas', '/vacios', '/tareas/12', '/vacios/3']) {
      expect(NotificationsNavigation.openRoute(route), isTrue);
      expect(NotificationsNavigation.route.value, route);
    }
    for (final route in [
      '/tareas/0',
      '/vacios/admin',
      '//vacios',
      '/tareas?url=evil',
    ]) {
      expect(NotificationsNavigation.openRoute(route), isFalse);
    }
    NotificationsNavigation.route.value = null;
  });

  testWidgets(
    'resumen abre vacíos y consulta al volver a primer plano, no por minuto',
    (tester) async {
      var requests = 0;
      final api = MobileApiClient(
        baseUrl: 'https://example.test',
        httpClient: MockClient((request) async {
          requests++;
          expect(request.url.queryParameters['modulo'], 'vacios');
          return http.Response(jsonEncode({'items': [], 'total': 0}), 200);
        }),
      );
      addTearDown(api.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: MisTareasPage(
            api: api,
            token: 'token',
            initialModule: 'vacios',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(requests, 1);
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(requests, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(minutes: 1));
      expect(requests, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(requests, 2);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
