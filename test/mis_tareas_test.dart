import 'dart:convert';
import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker/image_picker.dart';
import 'package:image/image.dart' as img;
import 'package:ficharqr/src/core/network/mobile_api_client.dart';
import 'package:ficharqr/src/core/network/work_models.dart';
import 'package:ficharqr/src/core/reuniones/notifications_navigation.dart';
import 'package:ficharqr/src/core/reuniones/push_service.dart';
import 'package:ficharqr/src/presentation/attendance/mis_tareas_page.dart';
import 'package:ficharqr/src/presentation/theme/app_theme.dart';

Map<String, dynamic> detail({String state = 'pendiente'}) => {
  'id': 7,
  'empresa_id': 1,
  'empleado_id': 10,
  'empleado_nombre': 'Ana',
  'tarea_nombre': 'Ordenar depósito',
  'fecha': '2026-12-15',
  'estado': state,
  'fecha_servidor': '2026-12-15T10:00:00-03:00',
  'revision': 1,
  'visto_at': '2026-12-15T09:00:00-03:00',
  'intento': 1,
  'instrucciones': 'Revisar los pasillos.',
  'pallets_asignados': 10,
  'tipo': null,
  'metricas': {
    'segundos_totales': 600,
    'segundos_pausa': 60,
    'segundos_efectivos': 540,
  },
  'evidencias': [],
  'pausas': [],
  'reportes': [],
};
const config = {
  'habilitado': true,
  'tipos': ['propios', 'competencia', 'mixtos'],
  'motivos_pausa': [
    {'id': 4, 'nombre': 'Otros', 'requiere_observacion': 1},
  ],
  'max_fotos': 5,
  'max_foto_bytes': 5242880,
};

Map<String, dynamic> _multipartFields(http.Request request) {
  final boundary = request.headers['content-type']!
      .split('boundary=')
      .last
      .replaceAll('"', '');
  final fields = <String, dynamic>{};
  for (final part in latin1.decode(request.bodyBytes).split('--$boundary')) {
    final end = part.indexOf('\r\n\r\n');
    if (end < 0) continue;
    final header = part.substring(0, end);
    if (header.contains('filename=')) continue;
    final name = RegExp(r'; name="([^"]+)"').firstMatch(header)?[1];
    if (name == null) continue;
    final raw = part.substring(end + 4);
    fields[name] = utf8.decode(
      latin1.encode(
        raw.endsWith('\r\n') ? raw.substring(0, raw.length - 2) : raw,
      ),
    );
  }
  return fields;
}

class Fixture {
  Fixture({String state = 'pendiente'}) : row = detail(state: state) {
    api = MobileApiClient(
      baseUrl: 'https://example.test',
      httpClient: MockClient((request) async {
        expect(request.headers['Authorization'], 'Bearer token');
        final path = request.url.path;
        if (request.method == 'GET') gets[path] = (gets[path] ?? 0) + 1;
        if (request.method == 'POST') {
          requests.add(request);
          final multipart =
              request.headers['content-type']?.startsWith('multipart/') == true;
          final body = multipart
              ? _multipartFields(request)
              : jsonDecode(request.body) as Map<String, dynamic>;
          posts.add({'action': path.split('/').last, ...body});
          if (holdPost != null) await holdPost!.future;
          if (failures > 0) {
            failures--;
            return response({
              'error': 'No se pudo guardar el reporte',
            }, status: failureStatus);
          }
          if (conflict) {
            row = {
              ...row,
              'estado': 'cancelada',
              'motivo_anulacion': 'Cambio de planificación',
              'revision': 8,
            };
            return response({'error': 'Revisión desactualizada'}, status: 409);
          }
          final action = path.split('/').last;
          row = {
            ...row,
            'revision': (row['revision'] as int) + 1,
            'estado': switch (action) {
              'iniciar' || 'reanudar' => 'en_curso',
              'pausar' => 'pausada',
              'finalizar' || 'no_realizar' => 'finalizada',
              _ => row['estado'],
            },
            if (action == 'ver') 'visto_at': '2026-12-15T10:00:00-03:00',
            if (body['tipo_envases'] != null) 'tipo': body['tipo_envases'],
          };
          return response({'repetido': false, 'asignacion': row});
        }
        if (path.endsWith('/config')) return response(config);
        if (path.endsWith('/bandeja')) {
          return response({
            'items': items,
            'total': items.length,
            'activa': active,
          });
        }
        return response(row);
      }),
    );
  }
  late MobileApiClient api;
  Map<String, dynamic> row;
  Map<String, dynamic>? active;
  List<Map<String, dynamic>> items = [];
  final List<Map<String, dynamic>> posts = [];
  final Map<String, int> gets = {};
  final List<http.Request> requests = [];
  int failures = 0;
  int failureStatus = 503;
  bool conflict = false;
  Completer<void>? holdPost;
  http.Response response(Object data, {int status = 200}) => http.Response(
    jsonEncode(data),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
  Widget page({String module = 'tareas'}) => MaterialApp(
    home: WorkDetailPage(
      api: api,
      token: 'token',
      reference: WorkReference(module, 7),
      imagePicker: _ReportImagePicker(),
    ),
  );
}

class _ReportImagePicker extends ImagePicker {
  @override
  Future<XFile?> pickImage({
    required ImageSource source,
    double? maxWidth,
    double? maxHeight,
    int? imageQuality,
    CameraDevice preferredCameraDevice = CameraDevice.rear,
    bool requestFullMetadata = true,
  }) async => XFile.fromData(
    Uint8List.fromList(img.encodeJpg(img.Image(width: 8, height: 8))),
    name: 'evidencia.jpg',
    mimeType: 'image/jpeg',
  );
}

void main() {
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
  });

  test(
    'tiempos autoritativos: pausa, ejecución, cierre y valores desconocidos',
    () {
      final row = detail(state: 'en_curso');
      expect(workTimes(row, const Duration(seconds: 10)), {
        'Total': 610,
        'Pausas': 60,
        'Efectivo': 550,
      });
      row['estado'] = 'pausada';
      expect(workTimes(row, const Duration(seconds: 10)), {
        'Total': 610,
        'Pausas': 70,
        'Efectivo': 540,
      });
      for (final state in [
        'cancelada',
        'aprobada',
        'finalizada',
        'desconocido',
      ]) {
        row['estado'] = state;
        expect(workTimes(row, const Duration(hours: 3))['Total'], 600);
      }
      expect(workTimes({}, Duration.zero)['Total'], isNull);
    },
  );

  test('identidad compuesta y rutas estrictas de notificaciones', () {
    expect(
      const WorkReference('tareas', 7).key,
      isNot(const WorkReference('vacios', 7).key),
    );
    for (final module in ['tareas', 'vacios']) {
      expect(NotificationsNavigation.openRoute('/$module/7'), isTrue);
      expect(WorkReference.fromRoute('/$module/7')!.id, 7);
    }
    expect(WorkReference.fromRoute('https://evil.test/tareas/7'), isNull);
    expect(WorkReference.fromRoute('/tareas/0'), isNull);
    expect(pushTypes, containsAll(['tarea_diaria', 'vacios_asignacion']));
    NotificationsNavigation.route.value = null;
  });

  test(
    'snapshot persistido conserva UUID, tipos y bytes ante cambios del formulario',
    () {
      final bytes = Uint8List.fromList([1, 2, 3]);
      final body = <String, dynamic>{
        'envio_id': 'same',
        'revision': 2,
        'cantidad': 20,
      };
      final command = WorkCommand(
        action: 'reportar',
        body: body,
        photos: [bytes],
      );
      bytes[0] = 9;
      body['revision'] = 8;
      final restored = WorkCommand.decode(command.encode());
      expect(restored.body, {
        'envio_id': 'same',
        'revision': 2,
        'cantidad': 20,
      });
      expect(restored.photos.single, [1, 2, 3]);
    },
  );

  test('multipart repite fotos con Bearer y no usa JSON base64', () async {
    final api = MobileApiClient(
      baseUrl: 'https://example.test',
      httpClient: MockClient((request) async {
        expect(
          request.url.path,
          '/api/v1/mobile/vacios/asignaciones/7/reportar',
        );
        expect(request.headers['Authorization'], 'Bearer token');
        expect(
          request.headers['content-type'],
          startsWith('multipart/form-data; boundary='),
        );
        expect('name="fotos"'.allMatches(request.body).length, 2);
        expect(request.body, contains('name="revision"\r\n\r\n3'));
        return http.Response('{"asignacion":{"id":7},"repetido":true}', 200);
      }),
    );
    addTearDown(api.dispose);
    await api.executeWork(
      token: 'token',
      module: 'vacios',
      id: 7,
      action: 'reportar',
      body: {'envio_id': 'same', 'revision': 3},
      photos: [
        Uint8List.fromList([1]),
        Uint8List.fromList([2]),
      ],
    );
  });

  Future<void> mount(
    WidgetTester tester,
    Fixture f, {
    String module = 'tareas',
  }) async {
    await tester.binding.setSurfaceSize(const Size(700, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(f.api.dispose);
    await tester.pumpWidget(f.page(module: module));
    await tester.pumpAndSettle();
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
  }

  Future<void> confirm(WidgetTester tester) async {
    await tester.tap(find.byKey(const ValueKey('work-action-submit')));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'abrir registra visto, nunca inicia; inicio requiere confirmación',
    (tester) async {
      final f = Fixture();
      f.row['visto_at'] = null;
      await mount(tester, f);
      expect(f.posts.map((p) => p['action']), ['ver']);
      await tester.tap(find.text('Iniciar'));
      await tester.pumpAndSettle();
      expect(f.posts.length, 1);
      await confirm(tester);
      expect(f.posts.last['action'], 'iniciar');
      expect(f.posts.last['revision'], 2);
      expect(find.text('Pausar'), findsOneWidget);
      await finish(tester);
    },
  );

  for (final future in [false, true]) {
    testWidgets(
      'bloquea inicio por ${future ? 'fecha futura' : 'actividad de otro módulo'}',
      (tester) async {
        final f = Fixture();
        if (future) {
          f.row['fecha'] = '2026-12-16';
        } else {
          f.active = {'id': 7, 'modulo': 'vacios'};
        }
        await mount(tester, f);
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Iniciar'),
              )
              .onPressed,
          isNull,
        );
        expect(f.posts, isEmpty);
        await finish(tester);
      },
    );
  }

  testWidgets('pausa exige observación según catálogo', (tester) async {
    final f = Fixture(state: 'en_curso');
    await mount(tester, f);
    await tester.tap(find.text('Pausar'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Otros').last);
    await tester.pumpAndSettle();
    await confirm(tester);
    expect(f.posts, isEmpty);
    expect(find.text('Este motivo requiere una observación.'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'Esperando material');
    await confirm(tester);
    expect(f.posts.single['motivo_id'], 4);
    expect(find.text('Reanudar'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('respeta el tipo asignado al iniciar y finalizar', (
    tester,
  ) async {
    final f = Fixture();
    f.row.addAll({'modo_registro': 'por_tipo', 'tipo': 'competencia'});
    await mount(tester, f, module: 'vacios');
    await tester.tap(find.text('Iniciar'));
    await tester.pumpAndSettle();
    expect(find.text('Tipo asignado: competencia'), findsOneWidget);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    await confirm(tester);
    expect(f.posts.single.containsKey('tipo_envases'), isFalse);
    await tester.tap(find.text('Finalizar'));
    await tester.pumpAndSettle();
    expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
    await tester.enterText(
      find.byType(TextFormField).first,
      '${f.row['pallets_asignados']}',
    );
    await confirm(tester);
    expect(f.posts.length, 2);
    expect(f.posts.last.containsKey('tipo_envases'), isFalse);
    await finish(tester);
  });

  testWidgets('cajones conserva unidad asignada y convierte al finalizar', (
    tester,
  ) async {
    final f = Fixture(state: 'en_curso');
    f.row.addAll({
      'modo_registro': 'por_tipo',
      'tipo': 'propios',
      'pallets_asignados': 1.5,
      'cantidad_asignada': 75,
      'unidad_asignacion': 'cajones',
    });
    await mount(tester, f, module: 'vacios');
    expect(find.text('Objetivo: 75 cajones'), findsOneWidget);
    await tester.tap(find.text('Finalizar'));
    await tester.pumpAndSettle();
    expect(find.text('Cajones totales'), findsOneWidget);
    expect(find.text('Cajones adicionales (0 a 49)'), findsNothing);
    await tester.enterText(find.byType(TextFormField).first, '75');
    await confirm(tester);
    expect(f.posts.single['pallets_completos'], 1);
    expect(f.posts.single['cajones_adicionales'], 25);
    await finish(tester);
  });

  testWidgets('vacíos muestra el objetivo y el estado del servidor', (
    tester,
  ) async {
    final f = Fixture(state: 'finalizada');
    f.row['kpi_productividad'] = {
      'estado': 'amarillo',
      'valor': 5.8,
      'objetivo': 6,
      'porcentaje': 96.7,
      'angulo': 116,
      'escala_max': 9,
    };
    await mount(tester, f, module: 'vacios');
    expect(find.text('Cerca del objetivo'), findsOneWidget);
    expect(find.text('Objetivo: 6 pallets/h'), findsOneWidget);
    expect(find.text('Cumplimiento: 96.7 %'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('tipo de envases no se preselecciona', (tester) async {
    final f = Fixture();
    await mount(tester, f, module: 'vacios');
    expect(find.textContaining('Tipo pendiente de informar'), findsOneWidget);
    await tester.tap(find.text('Iniciar'));
    await tester.pumpAndSettle();
    await confirm(tester);
    expect(f.posts, isEmpty);
    expect(find.text('Seleccioná el tipo real.'), findsOneWidget);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('mixtos').last);
    await tester.pumpAndSettle();
    await confirm(tester);
    expect(f.posts.single['tipo_envases'], 'mixtos');
    await finish(tester);
  });

  testWidgets('cierre de vacíos valida cajones y diferencia con el objetivo', (
    tester,
  ) async {
    final f = Fixture(state: 'en_curso');
    f.row['tipo'] = 'propios';
    await mount(tester, f, module: 'vacios');
    await tester.tap(find.text('Finalizar'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), '8');
    await tester.enterText(find.byType(TextFormField).at(1), '50');
    await confirm(tester);
    expect(f.posts, isEmpty);
    await tester.enterText(find.byType(TextFormField).at(1), '25');
    await confirm(tester);
    expect(f.posts, isEmpty);
    await tester.enterText(
      find.byType(TextFormField).at(2),
      'Quedó material pendiente',
    );
    await confirm(tester);
    expect(f.posts.single['pallets_completos'], 8);
    expect(f.posts.single['cajones_adicionales'], 25);
    expect(find.text('Reanudar'), findsNothing);
    await finish(tester);
  });

  testWidgets('tramos: cierre suma 5 propios, 4 competencia y 3 mixtos', (
    tester,
  ) async {
    final f = Fixture(state: 'en_curso');
    f.row.addAll({
      'modo_registro': 'tramos',
      'pallets_asignados': 12,
      'tramo_activo_id': 3,
      'tramos': [
        {
          'id': 1,
          'tipo': 'propios',
          'fin': '2026-12-16',
          'cajones_reales': 250,
        },
        {
          'id': 2,
          'tipo': 'competencia',
          'fin': '2026-12-16',
          'cajones_reales': 200,
        },
        {'id': 3, 'tipo': 'mixtos', 'fin': null, 'cajones_reales': null},
      ],
    });
    await mount(tester, f, module: 'vacios');
    await tester.tap(find.text('Finalizar'));
    await tester.pumpAndSettle();
    expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).at(0), '3');
    await tester.pumpAndSettle();
    expect(find.text('mixtos: 3 pallets + 0 cajones'), findsOneWidget);
    await confirm(tester);
    expect(f.posts.single['desglose'], {
      'propios': 250,
      'competencia': 200,
      'mixtos': 150,
    });
    expect(f.posts.single['pallets_completos'], 3);
    expect(f.posts.single.containsKey('tipo_envases'), isFalse);
    expect(f.posts.single['observacion_tramo'], '');
    await finish(tester);
  });

  testWidgets(
    'tramos: nuevo lote exige justificar producción cero y permite repetir tipo',
    (tester) async {
      final f = Fixture(state: 'en_curso');
      f.row.addAll({
        'modo_registro': 'tramos',
        'tramo_activo_id': 1,
        'tramos': [
          {'id': 1, 'tipo': 'propios', 'fin': null, 'cajones_reales': null},
        ],
      });
      await mount(tester, f, module: 'vacios');
      await tester.tap(find.text('Cambiar tipo / nuevo lote'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('propios').last);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).at(0), '0');
      await confirm(tester);
      expect(f.posts, isEmpty);
      await tester.enterText(
        find.byType(TextFormField).at(2),
        'Lote sin material',
      );
      await confirm(tester);
      expect(f.posts.single['action'], 'cambiar_tipo');
      expect(f.posts.single['tipo_envases'], 'propios');
      expect(f.posts.single['observacion_tramo'], 'Lote sin material');
      expect(f.posts.single.containsKey('desglose'), isFalse);
      await finish(tester);
    },
  );

  testWidgets('devolución exige foto del intento actual', (tester) async {
    final f = Fixture(state: 'en_curso');
    f.row.addAll({
      'foto_requerida': 1,
      'intento': 2,
      'evidencias': [
        {'intento': 1, 'observacion': 'Anterior', 'fotos': []},
      ],
    });
    await mount(tester, f);
    await tester.tap(find.text('Finalizar'));
    await tester.pumpAndSettle();
    await confirm(tester);
    expect(f.posts, isEmpty);
    expect(
      find.text('Completá la tarea con una foto del intento actual.'),
      findsOneWidget,
    );
    await finish(tester);
  });

  testWidgets('409 refresca anulación sin reenviar automáticamente', (
    tester,
  ) async {
    final f = Fixture(state: 'en_curso')..conflict = true;
    await mount(tester, f);
    await tester.tap(find.text('Finalizar'));
    await tester.pumpAndSettle();
    await confirm(tester);
    expect(f.posts.length, 1);
    expect(
      find.textContaining('Anulada: Cambio de planificación'),
      findsOneWidget,
    );
    expect(find.text('Pausar'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Finalizar'), findsNothing);
    await finish(tester);
  });

  testWidgets(
    'envío incierto se recupera al reabrir con el mismo UUID y revisión',
    (tester) async {
      final f = Fixture()..failures = 1;
      await mount(tester, f);
      await tester.tap(find.text('Iniciar'));
      await tester.pumpAndSettle();
      await confirm(tester);
      expect(find.text('Reintentar envío'), findsOneWidget);
      final original = Map.of(f.posts.single);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      await tester.pumpWidget(f.page());
      await tester.pumpAndSettle();
      await tester.tap(find.text('Reintentar envío'));
      await tester.pumpAndSettle();
      expect(f.posts.length, 2);
      expect(f.posts.last, original);
      expect(find.text('Reintentar envío'), findsNothing);
      await finish(tester);
    },
  );

  testWidgets('polling detecta anulación sin push y congela controles', (
    tester,
  ) async {
    final f = Fixture(state: 'en_curso');
    await mount(tester, f);
    f.row = {
      ...f.row,
      'estado': 'cancelada',
      'motivo_anulacion': 'Reorganización',
    };
    await tester.pump(const Duration(seconds: 31));
    await tester.pumpAndSettle();
    expect(find.textContaining('Anulada: Reorganización'), findsOneWidget);
    expect(find.text('Pausar'), findsNothing);
    await finish(tester);
  });

  testWidgets(
    'bandeja conserva IDs coincidentes y las dos secciones solicitadas',
    (tester) async {
      final f = Fixture();
      addTearDown(f.api.dispose);
      f.items = [
        {
          'id': 9,
          'modulo': 'tareas',
          'titulo': 'Tarea del día siguiente',
          'fecha': '2026-12-16',
          'hora_programada': '07:30',
          'estado': 'pendiente',
        },
        {
          'id': 7,
          'modulo': 'tareas',
          'titulo': 'Ordenar pasillos',
          'hora_programada': '08:30:00',
          'atrasada': true,
          'fecha': '2026-12-15',
          'estado': 'pendiente',
        },
        {
          'id': 12,
          'modulo': 'tareas',
          'titulo': 'Control terminado',
          'fecha': '2026-12-15',
          'estado': 'aprobada',
        },
        {
          'id': 7,
          'modulo': 'vacios',
          'titulo': 'Retornables',
          'fecha': '2026-12-15',
          'estado': 'pendiente',
        },
      ];
      final access = ValueNotifier(false);
      var opened = false;
      await tester.pumpWidget(
        MaterialApp(
          home: MisTareasPage(
            api: f.api,
            token: 'token',
            cargaAccess: access,
            onOpenCargas: () async {
              opened = true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Validación de cargas'), findsNothing);
      access.value = true;
      await tester.pumpAndSettle();
      await tester.tap(find.text('Validación de cargas'));
      expect(opened, isTrue);
      expect(find.text('Ordenar pasillos'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Ordenar pasillos')).dy,
        lessThan(tester.getTopLeft(find.text('Tarea del día siguiente')).dy),
      );
      expect(find.text('08:30 h'), findsOneWidget);
      expect(find.text('Vencida'), findsWidgets);
      final requests = f.gets['/api/v1/mobile/tareas/bandeja'];
      await tester.pump(const Duration(minutes: 1));
      expect(f.gets['/api/v1/mobile/tareas/bandeja'], requests);
      expect(find.text('Control terminado'), findsNothing);
      await tester.tap(find.text('Historial'));
      await tester.pumpAndSettle();
      expect(find.text('Control terminado'), findsOneWidget);
      expect(find.text('Ordenar pasillos'), findsNothing);
      expect(find.text('Almacén'), findsNothing);
      await tester.tap(find.text('Clasificación de vacíos'));
      await tester.pumpAndSettle();
      expect(find.text('Retornables'), findsOneWidget);
      expect(find.text('Sin horario'), findsNothing);
      expect(find.text('Ordenar pasillos'), findsNothing);
      await finish(tester);
    },
  );

  testWidgets(
    'formulario conserva la revisión que el usuario estaba confirmando',
    (tester) async {
      final f = Fixture(state: 'en_curso');
      await mount(tester, f);
      await tester.tap(find.text('Finalizar'));
      await tester.pumpAndSettle();
      f.row = {...f.row, 'revision': 9};
      NotificationsNavigation.refresh.value++;
      await tester.pumpAndSettle();
      await confirm(tester);
      expect(f.posts.single['revision'], 1);
      await finish(tester);
    },
  );

  testWidgets('No realizada cierra sin iniciar y exige explicación', (
    tester,
  ) async {
    final f = Fixture();
    await mount(tester, f);
    await tester.tap(find.text('No realizada'));
    await tester.pumpAndSettle();
    await confirm(tester);
    expect(f.posts, isEmpty);
    await tester.enterText(find.byType(TextFormField), 'No llegó el material');
    await confirm(tester);
    expect(f.posts.single['action'], 'no_realizar');
    expect(f.posts.single['observacion'], 'No llegó el material');
    await finish(tester);
  });

  testWidgets('observación sin foto permitida; faltante sin foto rechazado', (
    tester,
  ) async {
    final f = Fixture(state: 'en_curso');
    await mount(tester, f, module: 'vacios');
    await tester.tap(find.text('Agregar reporte'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Faltante').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), '20');
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'Cajones incompletos',
    );
    await confirm(tester);
    expect(f.posts, isEmpty);
    expect(
      find.text('El faltante requiere al menos una foto.'),
      findsOneWidget,
    );
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Observación').last);
    await tester.pumpAndSettle();
    await confirm(tester);
    expect(f.posts.single['tipo'], 'observacion');
    expect(f.posts.single['descripcion'], 'Cajones incompletos');
    await finish(tester);
  });

  for (final size in [const Size(320, 640), const Size(740, 360)]) {
    testWidgets('reporte y cierre adaptables a $size', (tester) async {
      final f = Fixture(state: 'en_curso');
      await mount(tester, f, module: 'vacios');
      await tester.binding.setSurfaceSize(size);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Agregar reporte'));
      await tester.tap(find.text('Agregar reporte'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Finalizar'));
      await tester.tap(find.text('Finalizar'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await finish(tester);
    });
  }

  test(
    'fotos privadas envían Bearer y propagan 404 sin exponer enlaces',
    () async {
      final api = MobileApiClient(
        baseUrl: 'https://example.test',
        httpClient: MockClient((request) async {
          expect(request.url.path, '/api/v1/mobile/tareas/fotos/9');
          expect(request.url.query, isEmpty);
          expect(request.headers['Authorization'], 'Bearer token');
          return http.Response('{"error":"No encontrada"}', 404);
        }),
      );
      addTearDown(api.dispose);
      await expectLater(
        api.getWorkPhoto(token: 'token', module: 'tareas', id: 9),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 404)),
      );
    },
  );

  testWidgets(
    'actualiza el panel en 10 segundos sin repetir configuración ni bloquear botones',
    (tester) async {
      final f = Fixture(state: 'en_curso');
      await mount(tester, f);
      final before = Map.of(f.gets);
      f.row = {
        ...f.row,
        'estado': 'cancelada',
        'motivo_anulacion': 'Cambio desde web',
      };
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(
        f.gets['/api/v1/mobile/tareas/asignaciones/7'],
        before['/api/v1/mobile/tareas/asignaciones/7']! + 1,
      );
      expect(
        f.gets['/api/v1/mobile/tareas/config'],
        before['/api/v1/mobile/tareas/config'],
      );
      expect(
        f.gets['/api/v1/mobile/tareas/bandeja'],
        before['/api/v1/mobile/tareas/bandeja'],
      );
      expect(find.textContaining('Cambio desde web'), findsOneWidget);
      expect(find.text('Finalizar'), findsNothing);
      await finish(tester);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'operario: fechas legibles, acciones visibles y formulario con teclado $brightness',
      (tester) async {
        final f = Fixture(state: 'en_curso');
        f.row['tarea_nombre'] = 'Clasificación de vacíos';
        f.row['tipo'] = 'propios';
        f.row['pausas'] = [
          {
            'motivo_nombre': 'Desayuno',
            'inicio': '2026-12-16T08:55:07.682299-03:00',
            'fin': '2026-12-16T08:58:20.438877-03:00',
          },
        ];
        addTearDown(f.api.dispose);
        await tester.binding.setSurfaceSize(const Size(360, 800));
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(brightness: brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: const TextScaler.linear(1.15)),
              child: child!,
            ),
            home: WorkDetailPage(
              api: f.api,
              token: 'token',
              reference: const WorkReference('vacios', 7),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Finalizar').hitTestable(), findsOneWidget);
        expect(find.text('Pausar').hitTestable(), findsOneWidget);
        expect(find.text('15/12/2026'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.drag(find.byType(ListView), const Offset(0, -450));
        await tester.pumpAndSettle();
        expect(find.textContaining('16/12/2026 · 08:55'), findsOneWidget);
        expect(find.textContaining('682299'), findsNothing);
        await tester.tap(find.text('Agregar reporte'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text('Cámara').hitTestable(), findsOneWidget);
        expect(find.text('Galería').hitTestable(), findsOneWidget);
        expect(find.text('Enviar reporte').hitTestable(), findsOneWidget);
        expect(find.text('Camión (opcional)').hitTestable(), findsNothing);
        tester.view.viewInsets = const FakeViewPadding(bottom: 260);
        addTearDown(tester.view.resetViewInsets);
        await tester.pumpAndSettle();
        expect(
          tester.getRect(find.text('Enviar reporte')).bottom,
          lessThan(540),
        );
        expect(tester.takeException(), isNull);
        await finish(tester);
      },
    );
  }

  for (final status in [200, 400, 503]) {
    testWidgets(
      'faltante con foto envía lote, conserva datos y responde al operario ($status)',
      (tester) async {
        final f = Fixture(state: 'en_curso');
        f.row.addAll({
          'modo_registro': 'tramos',
          'tramo_activo_id': 42,
          'tramos': [
            {'id': 41, 'tipo': 'propios', 'fin': '2026-12-16T09:00:00-03:00'},
            {'id': 42, 'tipo': 'competencia', 'fin': null},
          ],
        });
        if (status != 200) {
          f.failures = 1;
          f.failureStatus = status;
        }
        await mount(tester, f, module: 'vacios');
        await tester.tap(find.text('Agregar reporte'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(DropdownButtonFormField<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Faltante').last);
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextFormField).at(0), '122');
        await tester.enterText(
          find.byType(TextFormField).at(1),
          'Faltó camión 5',
        );
        await tester.tap(find.text('Galería'));
        await tester.pumpAndSettle();
        expect(find.text('Quitar'), findsOneWidget);
        await confirm(tester);
        expect(f.posts.single['tramo_id'], '42');
        expect(f.posts.single['cantidad'], '122');
        expect(f.posts.single['descripcion'], 'Faltó camión 5');
        expect(
          latin1.decode(f.requests.single.bodyBytes),
          contains('name="fotos"; filename="foto_0.jpg"'),
        );
        if (status != 200) {
          expect(find.text('Quitar'), findsOneWidget);
          expect(
            find.widgetWithText(TextFormField, 'Faltó camión 5'),
            findsOneWidget,
          );
          expect(find.text('No se pudo guardar el reporte'), findsWidgets);
          await confirm(tester);
          expect(f.posts.length, 2);
          expect(
            f.posts.last['envio_id'],
            status == 503
                ? f.posts.first['envio_id']
                : isNot(f.posts.first['envio_id']),
          );
          expect(f.posts.last['tramo_id'], '42');
        }
        expect(find.text('Reporte enviado correctamente.'), findsOneWidget);
        expect(find.byKey(const ValueKey('work-action-submit')), findsNothing);
        await finish(tester);
      },
    );
  }

  testWidgets('reporte de tarea finalizada permite elegir un lote cerrado', (
    tester,
  ) async {
    final f = Fixture(state: 'finalizada');
    f.row.addAll({
      'modo_registro': 'tramos',
      'tramo_activo_id': null,
      'tramos': [
        {'id': 41, 'tipo': 'mixtos', 'fin': '2026-12-16T09:00:00-03:00'},
      ],
    });
    await mount(tester, f, module: 'vacios');
    await tester.tap(find.text('Agregar reporte'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).first,
      'Observación del lote cerrado',
    );
    await confirm(tester);
    expect(f.posts, isEmpty);
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lote #41 · mixtos · Cerrado').last);
    await tester.pumpAndSettle();
    await confirm(tester);
    expect(f.posts.single['tramo_id'], 41);
    expect(f.posts.single['tipo'], 'observacion');
    await finish(tester);
  });

  for (final module in ['tareas', 'vacios']) {
    testWidgets('$module: pausa bloquea finalizar y reanudar lo habilita', (
      tester,
    ) async {
      final f = Fixture(state: 'pausada');
      await mount(tester, f, module: module);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Finalizar'),
            )
            .onPressed,
        isNull,
      );
      expect(
        find.text('Reanudá la tarea para poder finalizar.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Reanudar'));
      await tester.pumpAndSettle();
      await confirm(tester);
      expect(f.posts.single['action'], 'reanudar');
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Finalizar'),
            )
            .onPressed,
        isNotNull,
      );
      expect(find.text('Pausar'), findsOneWidget);
      await finish(tester);
    });
  }

  for (final photo in [false, true]) {
    for (final status in [200, 400, 503]) {
      testWidgets(
        'tareas: observación con foto=$photo conserva el contenido ante $status',
        (tester) async {
          final f = Fixture(state: 'en_curso');
          if (status != 200) {
            f.failures = 1;
            f.failureStatus = status;
          }
          await mount(tester, f);
          await tester.tap(find.text('Agregar evidencia'));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byType(TextFormField).first,
            'Observación de la tarea',
          );
          if (photo) {
            await tester.tap(find.text('Galería'));
            await tester.pumpAndSettle();
          }
          await confirm(tester);
          expect(f.posts.single['action'], 'evidencia');
          expect(f.posts.single['observacion'], 'Observación de la tarea');
          if (status != 200) {
            expect(
              find.widgetWithText(TextFormField, 'Observación de la tarea'),
              findsOneWidget,
            );
            if (photo) expect(find.text('Quitar'), findsOneWidget);
            await confirm(tester);
            expect(f.posts.last['observacion'], 'Observación de la tarea');
            expect(
              f.posts.last['envio_id'],
              status == 503
                  ? f.posts.first['envio_id']
                  : isNot(f.posts.first['envio_id']),
            );
          }
          expect(
            find.text(
              photo
                  ? 'Evidencia enviada correctamente.'
                  : 'Observación enviada correctamente.',
            ),
            findsOneWidget,
          );
          await finish(tester);
        },
      );
    }
  }

  testWidgets('espera al servidor y bloquea doble envío de observaciones', (
    tester,
  ) async {
    final f = Fixture(state: 'en_curso')..holdPost = Completer<void>();
    await mount(tester, f);
    await tester.tap(find.text('Agregar evidencia'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).first,
      'Observación pendiente',
    );
    await tester.tap(find.byKey(const ValueKey('work-action-submit')));
    // Inspect the in-flight state without advancing to the HTTP timeout.
    for (var frame = 0; frame < 10; frame++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(f.posts.length, 1);
    expect(find.text('Enviando…'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const ValueKey('work-action-submit')),
          )
          .onPressed,
      isNull,
    );
    expect(
      find.widgetWithText(TextFormField, 'Observación pendiente'),
      findsOneWidget,
    );
    f.holdPost!.complete();
    await tester.pumpAndSettle();
    expect(find.text('Observación enviada correctamente.'), findsOneWidget);
    expect(f.posts.length, 1);
    await finish(tester);
  });

  testWidgets(
    'anulación durante reporte conserva texto y bloquea nuevo envío',
    (tester) async {
      final f = Fixture(state: 'en_curso')..conflict = true;
      await mount(tester, f, module: 'vacios');
      await tester.tap(find.text('Agregar reporte'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextFormField).first,
        'Datos conservados',
      );
      await confirm(tester);
      expect(f.posts.length, 1);
      expect(
        find.widgetWithText(TextFormField, 'Datos conservados'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.byKey(const ValueKey('work-action-submit')),
            )
            .onPressed,
        isNull,
      );
      await finish(tester);
    },
  );
}
