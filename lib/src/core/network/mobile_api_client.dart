import 'dart:convert';
import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../utils/app_logger.dart';
import 'feedback_api_models.dart';
import 'skap_api_models.dart';
import 'compromiso_models.dart';
import 'facial_policy_config.dart';

export 'compromiso_models.dart';

class MobileApiClient {
  static final _log = AppLogger.get('MobileApiClient');

  MobileApiClient({
    required this.baseUrl,
    this.mobileApiPrefix = '/api/v1/mobile',
    http.Client? httpClient,
  }) : _httpClient = httpClient ?? http.Client();

  final String baseUrl;

  Future<Map<String, dynamic>> getWork({
    required String token,
    required String module,
    String path = '/config',
    Map<String, String>? query,
  }) async => _reunionesResponse(
    await _safeGet(
      _uri('/$module$path').replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'consultar mis tareas',
    ),
  );

  Future<Map<String, dynamic>> executeWork({
    required String token,
    required String module,
    required int id,
    required String action,
    required Map<String, dynamic> body,
    List<Uint8List> photos = const [],
  }) async {
    final uri = _uri('/$module/asignaciones/$id/$action');
    if (photos.isEmpty) {
      return _reunionesResponse(
        await _safePost(
          uri,
          headers: _headers(token: token),
          body: jsonEncode(body),
          actionLabel: 'actualizar tarea',
        ),
      );
    }
    return _reunionesResponse(
      await _sendMultipartWithAuthRecovery(
        token: token,
        actionLabel: 'enviar evidencia',
        requestBuilder: (effectiveToken) async {
          final request = http.MultipartRequest('POST', uri);
          request.headers['Authorization'] = 'Bearer $effectiveToken';
          request.fields.addAll(body.map((k, v) => MapEntry(k, '$v')));
          for (var i = 0; i < photos.length; i++) {
            request.files.add(
              http.MultipartFile.fromBytes(
                'fotos',
                photos[i],
                filename: 'foto_$i.jpg',
              ),
            );
          }
          return request;
        },
      ),
    );
  }

  Future<Uint8List> getWorkPhoto({
    required String token,
    required String module,
    required int id,
  }) async {
    final response = await _safeGet(
      _uri('/$module/fotos/$id'),
      headers: _headers(token: token),
      actionLabel: 'consultar evidencia',
    );
    if (response.statusCode != 200) {
      throw ApiException(
        message: 'No se pudo cargar la fotografía.',
        statusCode: response.statusCode,
      );
    }
    return response.bodyBytes;
  }

  Future<Map<String, dynamic>> getVacationWorkflow({
    required String token,
    String path = '/semanas',
    bool team = false,
    Map<String, String>? query,
  }) async => _reunionesResponse(
    await _safeGet(
      _uri(
        '/me/${team ? 'equipo/' : ''}vacaciones$path',
      ).replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'consultar vacaciones',
    ),
  );

  Future<Map<String, dynamic>> postVacationWorkflow({
    required String token,
    required String path,
    bool team = false,
    Map<String, dynamic> body = const {},
  }) async => _reunionesResponse(
    await _safePost(
      _uri('/me/${team ? 'equipo/' : ''}vacaciones$path'),
      headers: _headers(token: token),
      body: jsonEncode(body),
      actionLabel: 'actualizar vacaciones',
    ),
  );

  Future<Map<String, dynamic>> getNotifications({
    required String token,
    String suffix = '',
    Map<String, String>? query,
  }) async => _reunionesResponse(
    await _safeGet(
      _uri('/me/notificaciones$suffix').replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'consultar notificaciones',
    ),
  );

  Future<Map<String, dynamic>> readNotifications({
    required String token,
    int? id,
    int? cutoff,
    String? module,
  }) async => _reunionesResponse(
    await _safePost(
      _uri(
        id == null
            ? '/me/notificaciones/leer-todas'
            : '/me/notificaciones/$id/leer',
      ),
      headers: _headers(token: token),
      body: jsonEncode(
        id == null
            ? {'hasta_id': cutoff, if (module != null) 'modulo': module}
            : {},
      ),
      actionLabel: 'marcar notificaciones como leidas',
    ),
  );

  Future<Map<String, dynamic>> getComunicados({
    required String token,
    int page = 1,
  }) async => _reunionesResponse(
    await _safeGet(
      _uri('/comunicados').replace(queryParameters: {'page': '$page'}),
      headers: _headers(token: token),
      actionLabel: 'consultar comunicados',
    ),
  );

  Future<Map<String, dynamic>> getComunicado({
    required String token,
    required int id,
  }) async => _reunionesResponse(
    await _safeGet(
      _uri('/comunicados/$id'),
      headers: _headers(token: token),
      actionLabel: 'abrir comunicado',
    ),
  );

  Future<void> leerTodosComunicados({required String token}) async {
    _reunionesResponse(
      await _safePost(
        _uri('/comunicados/leer-todos'),
        headers: _headers(token: token),
        body: '{}',
        actionLabel: 'marcar comunicados como leídos',
      ),
    );
  }

  Future<Uint8List> getComunicadoImagen({
    required String token,
    required int id,
  }) async {
    final response = await _safeGet(
      _uri('/comunicados/$id/imagen'),
      headers: _headers(token: token),
      actionLabel: 'cargar imagen del comunicado',
    );
    if (response.statusCode != 200) {
      throw ApiException(
        statusCode: response.statusCode,
        message: 'No se pudo cargar la imagen.',
      );
    }
    return response.bodyBytes;
  }

  Future<Map<String, dynamic>> getPushConfig({required String token}) async =>
      _reunionesResponse(
        await _safeGet(
          _uri('/push/config'),
          headers: _headers(token: token),
          actionLabel: 'consultar notificaciones',
        ),
      );

  Future<void> registerPushDevice({
    required String token,
    required String deviceToken,
    required String platform,
    required String appVersion,
  }) async {
    _reunionesResponse(
      await _safePost(
        _uri('/push/dispositivo'),
        headers: _headers(token: token),
        body: jsonEncode({
          'token': deviceToken,
          'plataforma': platform,
          'app_version': appVersion,
        }),
        actionLabel: 'registrar notificaciones',
      ),
    );
  }

  /// Contrato 1.47.0: confirma que un push llego (`recibido`) o que lo tocaron
  /// (`abierto`). Sin JWT: el servidor valida la firma `data.acuse` del push,
  /// asi funciona tambien desde el manejador en segundo plano.
  Future<void> acknowledgePush({
    required String envioId,
    required String signature,
    required String event,
  }) async {
    final response = await _safePost(
      _uri('/push/acuse'),
      headers: const {'Content-Type': 'application/json'},
      body: jsonEncode({
        'envio_id': envioId,
        'acuse': signature,
        'evento': event,
      }),
      actionLabel: 'confirmar la notificación',
      allowAuthRecovery: false,
    );
    if (response.statusCode != 200) {
      throw ApiException(message: 'Acuse rechazado (${response.statusCode}).');
    }
  }

  Future<void> removePushDevice({
    required String token,
    required String deviceToken,
  }) async {
    _reunionesResponse(
      await _safeDelete(
        _uri('/push/dispositivo'),
        // A previous account may be signing out while the provider has changed.
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        allowAuthRecovery: false,
        body: jsonEncode({'token': deviceToken}),
        actionLabel: 'quitar notificaciones',
      ),
    );
  }

  Future<Map<String, dynamic>> getReuniones({
    required String token,
    String path = '',
    Map<String, String>? query,
  }) async {
    _requireReunionesSession(token);
    final uri = _uri('/reuniones$path');
    return _reunionesResponse(
      await _safeGet(
        query == null ? uri : uri.replace(queryParameters: query),
        headers: _headers(token: token),
        actionLabel: 'consultar reuniones',
      ),
    );
  }

  Future<Map<String, dynamic>> registrarReunion({
    required String token,
    required String qr,
  }) async {
    _requireReunionesSession(token);
    return _reunionesResponse(
      await _safePost(
        _uri('/reuniones/registrar'),
        headers: _headers(token: token),
        body: jsonEncode({'qr': qr}),
        actionLabel: 'registrar asistencia a la reunión',
      ),
    );
  }

  void _requireReunionesSession(String token) {
    if (token.startsWith('offline_')) {
      throw ApiException(
        statusCode: 503,
        message:
            'Para consultar o registrar reuniones necesitás iniciar sesión con conexión. Tus fichadas offline siguen disponibles.',
      );
    }
  }

  Map<String, dynamic> _reunionesResponse(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        message: _extractApiError(
          response,
          fallback: 'No se pudo completar la operación de reuniones.',
        ).message,
        statusCode: response.statusCode,
      );
    }
    return _decodeObject(response.body);
  }

  Future<Map<String, dynamic>> getEpp({
    required String token,
    String path = '/config',
    Map<String, String>? query,
  }) async {
    final uri = _uri('/epp$path');
    return _cargaResponse(
      await _safeGet(
        query == null ? uri : uri.replace(queryParameters: query),
        headers: _headers(token: token),
        actionLabel: 'consultar EPP',
      ),
    );
  }

  /// Fetch saved sizes from their authoritative endpoint, alongside the catalog.
  Future<Map<String, dynamic>> getEppConfig({required String token}) async {
    final results = await Future.wait([
      getEpp(token: token),
      getEpp(token: token, path: '/talles'),
    ]);
    if (results[1]['items'] is! List) {
      throw const FormatException('Respuesta de talles inválida');
    }
    return {...results[0], 'talles': results[1]['items']};
  }

  Future<Map<String, dynamic>> writeEpp({
    required String token,
    required String path,
    required Map<String, dynamic> data,
    bool put = false,
  }) async {
    final uri = _uri('/epp$path');
    final response = await (put
        ? _safePut(
            uri,
            headers: _headers(token: token),
            body: jsonEncode(data),
            actionLabel: 'guardar EPP',
          )
        : _safePost(
            uri,
            headers: _headers(token: token),
            body: jsonEncode(data),
            actionLabel: 'guardar EPP',
          ));
    return _cargaResponse(response);
  }

  Future<Uint8List> getEppFile({
    required String token,
    required String path,
  }) async {
    final response = await _safeGet(
      _uri('/epp$path'),
      headers: _headers(token: token),
      actionLabel: 'consultar archivo de EPP',
    );
    if (response.statusCode != 200) {
      _cargaResponse(response);
    }
    return response.bodyBytes;
  }

  Future<Map<String, dynamic>> getReintegros({
    required String token,
    String path = '/config',
    Map<String, String>? query,
  }) async {
    final uri = _uri('/reintegros$path');
    try {
      final response = await _safeGet(
        query == null ? uri : uri.replace(queryParameters: query),
        headers: _headers(token: token),
        actionLabel: 'consultar reintegros',
      );
      if (response.statusCode == 404 &&
          (path == '/config' || path == '/solicitudes')) {
        throw ApiException(
          message:
              'Viáticos y reintegros todavía no está disponible en este servidor. Contactá a Administración para habilitar el módulo.',
          statusCode: 404,
        );
      }
      return _cargaResponse(response);
    } on ApiException catch (error) {
      // A failed CORS preflight hides the HTTP status from Flutter web.
      // Probe config without credentials or custom headers; never send user data.
      if (path == '/config' && error.statusCode == null) {
        try {
          final probe = await _httpClient
              .get(uri)
              .timeout(const Duration(seconds: 5));
          if (probe.statusCode == 404) {
            throw ApiException(
              message:
                  'Viáticos y reintegros todavía no está disponible en este servidor. Contactá a Administración para habilitar el módulo.',
              statusCode: 404,
            );
          }
        } on ApiException {
          rethrow;
        } catch (_) {
          /* Preserve the original connection error. */
        }
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> saveReintegro({
    required String token,
    int? id,
    required Map<String, dynamic> data,
    Map<String, List<Uint8List>> photos = const {},
  }) async {
    final uri = _uri('/reintegros/solicitudes${id == null ? '' : '/$id'}');
    final response = photos.values.every((p) => p.isEmpty)
        ? await (id == null
              ? _safePost(
                  uri,
                  headers: _headers(token: token),
                  body: jsonEncode(data),
                  actionLabel: 'guardar reintegro',
                )
              : _safePut(
                  uri,
                  headers: _headers(token: token),
                  body: jsonEncode(data),
                  actionLabel: 'guardar reintegro',
                ))
        : await _sendMultipartWithAuthRecovery(
            token: token,
            actionLabel: 'guardar reintegro',
            requestBuilder: (effectiveToken) async {
              final request = http.MultipartRequest(
                id == null ? 'POST' : 'PUT',
                uri,
              );
              request.headers['Authorization'] = 'Bearer $effectiveToken';
              for (final entry in data.entries) {
                if (entry.value != null) {
                  request.fields[entry.key] = entry.value is String
                      ? entry.value as String
                      : jsonEncode(entry.value);
                }
              }
              for (final entry in photos.entries) {
                for (var i = 0; i < entry.value.length; i++) {
                  request.files.add(
                    http.MultipartFile.fromBytes(
                      entry.key,
                      entry.value[i],
                      filename: '${entry.key}_$i.jpg',
                      contentType: http.MediaType('image', 'jpeg'),
                    ),
                  );
                }
              }
              return request;
            },
          );
    return _cargaResponse(response);
  }

  Future<Map<String, dynamic>> reintegroAction({
    required String token,
    required String path,
    required Map<String, dynamic> data,
  }) async => _cargaResponse(
    await _safePost(
      _uri('/reintegros$path'),
      headers: _headers(token: token),
      body: jsonEncode(data),
      actionLabel: 'actualizar reintegro',
    ),
  );

  Future<Uint8List> getReintegroPhoto({
    required String token,
    required int id,
    bool odometer = false,
  }) async {
    final response = await _safeGet(
      _uri('/reintegros/${odometer ? 'odometro' : 'fotos'}/$id'),
      headers: _headers(token: token),
      actionLabel: 'consultar comprobante',
    );
    if (response.statusCode != 200) {
      _cargaResponse(response);
    }
    return response.bodyBytes;
  }

  Future<Map<String, dynamic>> getSeguridad({
    required String token,
    String path = '/config',
  }) async {
    return _cargaResponse(
      await _safeGet(
        _uri('/seguridad$path'),
        headers: _headers(token: token),
        actionLabel: 'consultar Seguridad e Higiene',
      ),
    );
  }

  Future<Map<String, dynamic>> createSeguridad({
    required String token,
    required Map<String, String> fields,
    required List<Uint8List> fotos,
  }) async {
    final response = await _sendMultipartWithAuthRecovery(
      token: token,
      actionLabel: 'enviar reporte de seguridad',
      requestBuilder: (effectiveToken) async {
        final request = http.MultipartRequest(
          'POST',
          _uri('/seguridad/eventos'),
        );
        request.headers['Authorization'] = 'Bearer $effectiveToken';
        request.fields.addAll(fields);
        for (var i = 0; i < fotos.length; i++) {
          request.files.add(
            http.MultipartFile.fromBytes(
              'fotos',
              fotos[i],
              filename: 'foto_$i.jpg',
            ),
          );
        }
        return request;
      },
    );
    return _cargaResponse(response);
  }

  Future<Uint8List> getSeguridadFoto({
    required String token,
    required int id,
  }) async {
    final response = await _safeGet(
      _uri('/seguridad/fotos/$id'),
      headers: _headers(token: token),
      actionLabel: 'consultar foto de seguridad',
    );
    if (response.statusCode != 200) {
      throw ApiException(
        message: 'No se pudo cargar la foto.',
        statusCode: response.statusCode,
      );
    }
    return response.bodyBytes;
  }

  Future<Map<String, dynamic>> getCargas({
    required String token,
    String path = '',
  }) async {
    final response = await _safeGet(
      _uri('/cargas$path'),
      headers: _headers(token: token),
      actionLabel: 'consultar validaciones de carga',
    );
    return _cargaResponse(response);
  }

  Map<String, dynamic> _cargaResponse(http.Response response) {
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(
        message: _extractApiError(
          response,
          fallback: 'No se pudo completar la operación de carga.',
        ).message,
        statusCode: response.statusCode,
      );
    }
    return _decodeObject(response.body);
  }

  Future<Map<String, dynamic>> createCarga({
    required String token,
    required Map<String, String> fields,
    required List<Uint8List> fotos,
  }) async {
    final response = await _sendMultipartWithAuthRecovery(
      token: token,
      actionLabel: 'registrar la carga',
      requestBuilder: (effectiveToken) async {
        final request = http.MultipartRequest('POST', _uri('/cargas'));
        request.headers['Authorization'] = 'Bearer $effectiveToken';
        request.fields.addAll(fields);
        for (var i = 0; i < fotos.length; i++) {
          request.files.add(
            http.MultipartFile.fromBytes(
              'fotos',
              fotos[i],
              filename: 'foto_$i.jpg',
            ),
          );
        }
        return request;
      },
    );
    return _cargaResponse(response);
  }

  Future<Uint8List> getCargaFoto({
    required String token,
    required int id,
  }) async {
    final response = await _safeGet(
      _uri('/cargas/fotos/$id'),
      headers: _headers(token: token),
      actionLabel: 'consultar foto de carga',
    );
    if (response.statusCode != 200) {
      throw ApiException(
        message: 'No se pudo cargar la foto.',
        statusCode: response.statusCode,
      );
    }
    return response.bodyBytes;
  }

  final String mobileApiPrefix;
  http.Client _httpClient;
  String? Function()? _tokenProvider;
  Future<String?> Function(String expiredToken)? _onUnauthorizedRefresh;
  Future<void> Function()? _onUnauthorized;

  void configureAuth({
    String? Function()? tokenProvider,
    Future<String?> Function(String expiredToken)? onUnauthorizedRefresh,
    Future<void> Function()? onUnauthorized,
  }) {
    _tokenProvider = tokenProvider;
    _onUnauthorizedRefresh = onUnauthorizedRefresh;
    _onUnauthorized = onUnauthorized;
  }

  /// Reemplaza el cliente HTTP subyacente por uno con certificate pinning.
  /// Llamar una sola vez, justo despues de que [PinnedHttpClient.create]
  /// resuelva. Las solicitudes en vuelo no se ven afectadas.
  void upgradeHttpClient(http.Client pinnedClient) {
    _httpClient.close();
    _httpClient = pinnedClient;
    _log.info('HTTP client actualizado con certificate pinning');
  }

  Future<LoginResponse> login({
    required String dni,
    required String password,
    String? platform,
    String? deviceModel,
    String? appVersion,
  }) async {
    final body = <String, dynamic>{
      'dni': dni,
      'password': password,
      if (platform != null) 'platform': platform,
      if (deviceModel != null) 'device_model': deviceModel,
      if (appVersion != null) 'app_version': appVersion,
    };
    final response = await _safePost(
      _uri('/auth/login'),
      headers: _headers(),
      body: jsonEncode(body),
      actionLabel: 'iniciar sesión',
      allowAuthRecovery: false,
    );

    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo iniciar sesión.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        alertaFraude: error.alertaFraude,
        eventoId: error.eventoId,
        distanciaM: error.distanciaM,
        toleranciaM: error.toleranciaM,
        code: error.code,
        cooldownSegundosRestantes: error.cooldownSegundosRestantes,
      );
    }

    final json = _decodeObject(response.body);
    final token = json['token'];
    final empleadoJson = json['empleado'];

    if (token is! String || empleadoJson is! Map) {
      throw ApiException(
        message: 'Respuesta invalida del servidor en login.',
        statusCode: response.statusCode,
      );
    }

    return LoginResponse(
      token: token,
      empleado: EmployeeSummary.fromJson(
        Map<String, dynamic>.from(empleadoJson),
      ),
    );
  }

  Future<AttendanceConfig> getConfigAsistencia({required String token}) async {
    final response = await _safeGet(
      _uri('/me/config-asistencia'),
      headers: _headers(token: token),
      actionLabel: 'consultar configuración de asistencia',
    );

    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener la configuración de asistencia.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        alertaFraude: error.alertaFraude,
        eventoId: error.eventoId,
        distanciaM: error.distanciaM,
        toleranciaM: error.toleranciaM,
        code: error.code,
        cooldownSegundosRestantes: error.cooldownSegundosRestantes,
      );
    }

    final json = _decodeObject(response.body);
    return AttendanceConfig.fromJson(json);
  }

  Future<String> refreshToken({required String token}) async {
    final response = await _safePost(
      _uri('/auth/refresh'),
      headers: _headers(token: token),
      body: jsonEncode(<String, dynamic>{}),
      actionLabel: 'renovar sesión',
      allowAuthRecovery: false,
    );

    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo renovar la sesión.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        alertaFraude: error.alertaFraude,
        eventoId: error.eventoId,
        distanciaM: error.distanciaM,
        toleranciaM: error.toleranciaM,
        code: error.code,
        cooldownSegundosRestantes: error.cooldownSegundosRestantes,
      );
    }

    final json = _decodeObject(response.body);
    final newToken = json['token'];
    if (newToken is! String || newToken.trim().isEmpty) {
      throw ApiException(
        message: 'Respuesta inválida del servidor al renovar sesión.',
        statusCode: response.statusCode,
      );
    }
    return newToken.trim();
  }

  Future<EmployeeProfile> getMe({required String token}) async {
    final response = await _safeGet(
      _uri('/me'),
      headers: _headers(token: token),
      actionLabel: 'consultar perfil',
    );

    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el perfil.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        alertaFraude: error.alertaFraude,
        eventoId: error.eventoId,
        distanciaM: error.distanciaM,
        toleranciaM: error.toleranciaM,
        code: error.code,
        cooldownSegundosRestantes: error.cooldownSegundosRestantes,
      );
    }

    return EmployeeProfile.fromJson(_decodeObject(response.body));
  }

  String buildEmpleadoImagenUrl({required String dni, int? version}) {
    final safeDni = dni.trim();
    if (safeDni.isEmpty) {
      return '';
    }
    final base = _rootUri('/empleados/imagen/${Uri.encodeComponent(safeDni)}');
    final safeVersion = version;
    if (safeVersion == null || safeVersion <= 0) {
      return base.toString();
    }
    return base
        .replace(queryParameters: <String, String>{'v': safeVersion.toString()})
        .toString();
  }

  String buildAbsoluteUrl(String rawUrl) {
    final value = rawUrl.trim();
    if (value.isEmpty) {
      return '';
    }
    final parsed = Uri.tryParse(value);
    if (parsed != null && parsed.hasScheme && parsed.hasAuthority) {
      return value;
    }
    final path = value.startsWith('/') ? value : '/$value';
    return _rootUri(path).toString();
  }

  Future<AsistenciasPageResult> getAsistencias({
    required String token,
    int page = 1,
    int per = 20,
    String? desde,
    String? hasta,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'per_page': per.toString(),
    };
    final cleanDesde = desde?.trim();
    final cleanHasta = hasta?.trim();
    if (cleanDesde != null && cleanDesde.isNotEmpty) {
      query['desde'] = cleanDesde;
    }
    if (cleanHasta != null && cleanHasta.isNotEmpty) {
      query['hasta'] = cleanHasta;
    }

    final response = await _safeGet(
      _uri('/me/asistencias').replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'consultar historial de asistencias',
    );

    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener asistencias.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        alertaFraude: error.alertaFraude,
        eventoId: error.eventoId,
        distanciaM: error.distanciaM,
        toleranciaM: error.toleranciaM,
        code: error.code,
        cooldownSegundosRestantes: error.cooldownSegundosRestantes,
      );
    }

    return AsistenciasPageResult.fromJson(_decodeObject(response.body));
  }

  Future<EmployeeStatsResponse> getEstadisticas({
    required String token,
    String? desde,
    String? hasta,
  }) async {
    final query = <String, String>{};
    final cleanDesde = desde?.trim();
    final cleanHasta = hasta?.trim();
    if (cleanDesde != null && cleanDesde.isNotEmpty) {
      query['desde'] = cleanDesde;
    }
    if (cleanHasta != null && cleanHasta.isNotEmpty) {
      query['hasta'] = cleanHasta;
    }

    final response = await _safeGet(
      _uri(
        '/me/estadisticas',
      ).replace(queryParameters: query.isEmpty ? null : query),
      headers: _headers(token: token),
      actionLabel: 'consultar estadisticas',
    );

    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron obtener estadisticas.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        alertaFraude: error.alertaFraude,
        eventoId: error.eventoId,
        distanciaM: error.distanciaM,
        toleranciaM: error.toleranciaM,
        code: error.code,
        cooldownSegundosRestantes: error.cooldownSegundosRestantes,
      );
    }

    return EmployeeStatsResponse.fromJson(_decodeObject(response.body));
  }

  Future<void> reportDeviceStatus(String token, Map<String, dynamic> data) async {
    final response = await _safePost(
      _uri('/me/dispositivo'),
      headers: _headers(token: token),
      body: jsonEncode(data),
      actionLabel: 'informar estado del dispositivo',
      allowAuthRecovery: false,
    );
    if (response.statusCode != 204) {
      throw ApiException(message: 'No se pudo informar el estado', statusCode: response.statusCode);
    }
  }

  Future<DashboardResponse> getDashboard({
    required String token,
    bool soloInicio = false,
    String? periodo,
    String? desde,
    String? hasta,
  }) async {
    final query = <String, String>{if (soloInicio) 'vista': 'inicio'};
    if (periodo != null && periodo.trim().isNotEmpty) {
      query['periodo'] = periodo.trim();
    }
    if (desde != null && desde.trim().isNotEmpty) query['desde'] = desde.trim();
    if (hasta != null && hasta.trim().isNotEmpty) query['hasta'] = hasta.trim();
    final response = await _safeGet(
      _uri(
        '/me/dashboard',
      ).replace(queryParameters: query.isEmpty ? null : query),
      headers: _headers(token: token),
      actionLabel: 'consultar dashboard',
    );

    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el dashboard.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }

    return DashboardResponse.fromJson(_decodeObject(response.body));
  }

  Future<JustificacionesPageResult> getJustificaciones({
    required String token,
    int page = 1,
    int per = 20,
    String? estado,
    String? desde,
    String? hasta,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'per_page': per.toString(),
    };
    if (estado != null && estado.trim().isNotEmpty) {
      query['estado'] = estado.trim();
    }
    if (desde != null && desde.trim().isNotEmpty) {
      query['desde'] = desde.trim();
    }
    if (hasta != null && hasta.trim().isNotEmpty) {
      query['hasta'] = hasta.trim();
    }
    final response = await _safeGet(
      _uri('/me/justificaciones').replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'consultar justificaciones',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron obtener justificaciones.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return JustificacionesPageResult.fromJson(_decodeObject(response.body));
  }

  Future<JustificacionItem> createJustificacion({
    required String token,
    required String motivo,
    String? fecha,
    String? fechaDesde,
    String? fechaHasta,
    int? asistenciaId,
    String? archivo,
    List<JustificacionAdjuntoUpload>? adjuntos,
  }) async {
    final normalizedAdjuntos = _normalizeJustificacionAdjuntos(adjuntos);
    final body = <String, dynamic>{'motivo': motivo.trim()};
    if (fechaDesde != null && fechaDesde.trim().isNotEmpty) {
      body['fecha_desde'] = fechaDesde.trim();
    }
    if (fechaHasta != null && fechaHasta.trim().isNotEmpty) {
      body['fecha_hasta'] = fechaHasta.trim();
    }
    if (!body.containsKey('fecha_desde') &&
        fecha != null &&
        fecha.trim().isNotEmpty) {
      body['fecha'] = fecha.trim();
    }
    if (asistenciaId != null) body['asistencia_id'] = asistenciaId;
    if (archivo != null && archivo.trim().isNotEmpty) {
      body['archivo'] = archivo.trim();
    }
    if (normalizedAdjuntos.isEmpty) {
      final response = await _safePost(
        _uri('/me/justificaciones'),
        headers: _headers(token: token),
        body: jsonEncode(body),
        actionLabel: 'crear justificación',
      );
      if (response.statusCode != 200 && response.statusCode != 201) {
        final error = _extractApiError(
          response,
          fallback: 'No se pudo crear la justificación.',
        );
        throw ApiException(
          message: error.message,
          statusCode: response.statusCode,
          code: error.code,
        );
      }
      return JustificacionItem.fromJson(_decodeObject(response.body));
    }

    final response = await _sendJustificacionMultipart(
      token: token,
      method: 'POST',
      uri: _uri('/me/justificaciones'),
      fields: <String, String>{
        'motivo': motivo.trim(),
        if (fechaDesde != null && fechaDesde.trim().isNotEmpty)
          'fecha_desde': fechaDesde.trim(),
        if (fechaHasta != null && fechaHasta.trim().isNotEmpty)
          'fecha_hasta': fechaHasta.trim(),
        if (!((fechaDesde != null && fechaDesde.trim().isNotEmpty) ||
                (fechaHasta != null && fechaHasta.trim().isNotEmpty)) &&
            fecha != null &&
            fecha.trim().isNotEmpty)
          'fecha': fecha.trim(),
        if (asistenciaId != null) 'asistencia_id': asistenciaId.toString(),
        if (archivo != null) 'archivo': archivo.trim(),
      },
      adjuntos: normalizedAdjuntos,
      actionLabel: 'crear justificación',
    );
    if (response.statusCode != 200 && response.statusCode != 201) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo crear la justificación.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return JustificacionItem.fromJson(_decodeObject(response.body));
  }

  Future<void> deleteJustificacion({
    required String token,
    required int id,
  }) async {
    final response = await _safeDelete(
      _uri('/me/justificaciones/$id'),
      headers: _headers(token: token),
      actionLabel: 'eliminar justificación',
    );
    if (response.statusCode != 200 && response.statusCode != 204) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo eliminar la justificación.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
  }

  Future<AdelantoResumenResponse> getAdelantoResumen({
    required String token,
  }) async {
    final response = await _safeGet(
      _uri('/me/adelantos/resumen'),
      headers: _headers(token: token),
      actionLabel: 'consultar resumen de adelantos',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el resumen de adelantos.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return AdelantoResumenResponse.fromJson(_decodeObject(response.body));
  }

  Future<AdelantoEstadoResponse> getAdelantoEstado({
    required String token,
  }) async {
    final response = await _safeGet(
      _uri('/me/adelantos/estado'),
      headers: _headers(token: token),
      actionLabel: 'consultar adelanto',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo consultar el estado del adelanto.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return AdelantoEstadoResponse.fromJson(_decodeObject(response.body));
  }

  Future<AdelantoItem> createAdelanto({required String token}) async {
    final response = await _safePost(
      _uri('/me/adelantos'),
      headers: _headers(token: token),
      body: '{}',
      actionLabel: 'solicitar adelanto',
    );
    if (response.statusCode != 200 && response.statusCode != 201) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo solicitar el adelanto.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return AdelantoItem.fromJson(_decodeObject(response.body));
  }

  Future<AdelantoItem> getAdelanto({
    required String token,
    required int id,
  }) async {
    final response = await _safeGet(
      _uri('/me/adelantos/$id'),
      headers: _headers(token: token),
      actionLabel: 'consultar adelanto',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el adelanto.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return AdelantoItem.fromJson(_decodeObject(response.body));
  }

  Future<AdelantosPageResult> getAdelantos({
    required String token,
    int page = 1,
    int per = 20,
    String? estado,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'per_page': per.toString(),
    };
    if (estado != null && estado.trim().isNotEmpty) {
      query['estado'] = estado.trim();
    }
    final response = await _safeGet(
      _uri('/me/adelantos').replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'consultar historial de adelantos',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el historial de adelantos.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return AdelantosPageResult.fromJson(_decodeObject(response.body));
  }

  Future<VacacionesPageResult> getVacaciones({
    required String token,
    int page = 1,
    int per = 20,
    String? estado,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'per_page': per.toString(),
    };
    if (estado != null && estado.trim().isNotEmpty) {
      query['estado'] = estado.trim();
    }
    final response = await _safeGet(
      _uri('/me/vacaciones').replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'consultar vacaciones',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron obtener las vacaciones.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return VacacionesPageResult.fromJson(_decodeObject(response.body));
  }

  Future<VacacionesResumenResponse> getVacacionesResumen({
    required String token,
    int? anio,
  }) async {
    final query = <String, String>{};
    if (anio != null) query['anio'] = anio.toString();
    final response = await _safeGet(
      _uri(
        '/vacaciones/resumen',
      ).replace(queryParameters: query.isEmpty ? null : query),
      headers: _headers(token: token),
      actionLabel: 'consultar resumen de vacaciones',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el resumen de vacaciones.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return VacacionesResumenResponse.fromJson(_decodeObject(response.body));
  }

  Future<VacacionesMovimientosResponse> getVacacionesMovimientos({
    required String token,
    int? anio,
  }) async {
    final query = <String, String>{};
    if (anio != null) query['anio'] = anio.toString();
    final response = await _safeGet(
      _uri(
        '/vacaciones/movimientos',
      ).replace(queryParameters: query.isEmpty ? null : query),
      headers: _headers(token: token),
      actionLabel: 'consultar movimientos de vacaciones',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron obtener los movimientos de vacaciones.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return VacacionesMovimientosResponse.fromJson(_decodeObject(response.body));
  }

  Future<VacacionesSolicitudResponse> solicitarVacaciones({
    required String token,
    required String fechaDesde,
    required String fechaHasta,
    String? observacion,
  }) async {
    final body = <String, dynamic>{
      'fecha_desde': fechaDesde,
      'fecha_hasta': fechaHasta,
    };
    if (observacion != null && observacion.trim().isNotEmpty) {
      body['observacion'] = observacion.trim();
    }
    final response = await _safePost(
      _uri('/vacaciones/solicitar'),
      headers: _headers(token: token),
      body: jsonEncode(body),
      actionLabel: 'solicitar vacaciones',
    );
    if (response.statusCode != 200 && response.statusCode != 201) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo solicitar las vacaciones.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return VacacionesSolicitudResponse.fromJson(_decodeObject(response.body));
  }

  Future<VacacionItem> getVacacion({
    required String token,
    required int id,
  }) async {
    final response = await _safeGet(
      _uri('/me/vacaciones/$id'),
      headers: _headers(token: token),
      actionLabel: 'consultar vacación',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener la vacacion.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return VacacionItem.fromJson(_decodeObject(response.body));
  }

  Future<VacacionItem> createVacacion({
    required String token,
    required String fechaDesde,
    required String fechaHasta,
    String? observaciones,
  }) async {
    final body = <String, dynamic>{
      'fecha_desde': fechaDesde,
      'fecha_hasta': fechaHasta,
    };
    if (observaciones != null && observaciones.trim().isNotEmpty) {
      body['observaciones'] = observaciones.trim();
    }
    final response = await _safePost(
      _uri('/me/vacaciones'),
      headers: _headers(token: token),
      body: jsonEncode(body),
      actionLabel: 'solicitar vacaciones',
    );
    if (response.statusCode != 200 && response.statusCode != 201) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo solicitar las vacaciones.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return VacacionItem.fromJson(_decodeObject(response.body));
  }

  Future<VacacionItem> updateVacacion({
    required String token,
    required int id,
    String? fechaDesde,
    String? fechaHasta,
    String? observaciones,
  }) async {
    final body = <String, dynamic>{};
    if (fechaDesde != null) body['fecha_desde'] = fechaDesde;
    if (fechaHasta != null) body['fecha_hasta'] = fechaHasta;
    if (observaciones != null) body['observaciones'] = observaciones.trim();
    final response = await _safePut(
      _uri('/me/vacaciones/$id'),
      headers: _headers(token: token),
      body: jsonEncode(body),
      actionLabel: 'actualizar vacación',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo actualizar la vacacion.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return VacacionItem.fromJson(_decodeObject(response.body));
  }

  Future<void> deleteVacacion({required String token, required int id}) async {
    final response = await _safeDelete(
      _uri('/me/vacaciones/$id'),
      headers: _headers(token: token),
      actionLabel: 'cancelar vacación',
    );
    if (response.statusCode != 200 && response.statusCode != 204) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo cancelar la vacacion.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
  }

  Future<FrancosPageResult> getFrancos({
    required String token,
    int page = 1,
    int per = 20,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'per_page': per.toString(),
    };
    final response = await _safeGet(
      _uri('/me/francos').replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'consultar francos',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron obtener los francos.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return FrancosPageResult.fromJson(_decodeObject(response.body));
  }

  Future<FrancoItem> getFranco({required String token, required int id}) async {
    final response = await _safeGet(
      _uri('/me/francos/$id'),
      headers: _headers(token: token),
      actionLabel: 'consultar franco',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el franco.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return FrancoItem.fromJson(_decodeObject(response.body));
  }

  Future<LegajoEventosPageResult> getLegajoEventos({
    required String token,
    int page = 1,
    int per = 20,
    int? tipoId,
    String? estado,
    String? severidad,
    String? desde,
    String? hasta,
    String? queryText,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'per_page': per.toString(),
      if (tipoId != null) 'tipo_id': tipoId.toString(),
      if (estado != null && estado.trim().isNotEmpty) 'estado': estado.trim(),
      if (severidad != null && severidad.trim().isNotEmpty)
        'severidad': severidad.trim(),
      if (desde != null && desde.trim().isNotEmpty) 'desde': desde.trim(),
      if (hasta != null && hasta.trim().isNotEmpty) 'hasta': hasta.trim(),
      if (queryText != null && queryText.trim().isNotEmpty)
        'q': queryText.trim(),
    };
    final response = await _safeGet(
      _uri('/me/legajo/eventos').replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'consultar legajo',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el legajo.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return LegajoEventosPageResult.fromJson(_decodeObject(response.body));
  }

  Future<LegajoResumenResponse> getLegajoResumen({
    required String token,
    String? periodo,
    String? desde,
    String? hasta,
  }) async {
    final query = <String, String>{
      if (periodo != null && periodo.trim().isNotEmpty)
        'periodo': periodo.trim(),
      if (desde != null && desde.trim().isNotEmpty) 'desde': desde.trim(),
      if (hasta != null && hasta.trim().isNotEmpty) 'hasta': hasta.trim(),
    };
    final response = await _safeGet(
      _uri('/me/legajo/resumen').replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'consultar resumen de legajo',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el resumen del legajo.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return LegajoResumenResponse.fromJson(_decodeObject(response.body));
  }

  Future<LegajoTiposEventoResponse> getLegajoTiposEvento({
    required String token,
  }) async {
    final response = await _safeGet(
      _uri('/me/legajo/tipos-evento'),
      headers: _headers(token: token),
      actionLabel: 'consultar tipos de legajo',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron obtener los tipos de legajo.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return LegajoTiposEventoResponse.fromJson(_decodeObject(response.body));
  }

  Future<LegajoEventoItem> getLegajoEventoDetalle({
    required String token,
    required int id,
  }) async {
    final response = await _safeGet(
      _uri('/me/legajo/eventos/$id'),
      headers: _headers(token: token),
      actionLabel: 'consultar evento de legajo',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el evento del legajo.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return LegajoEventoItem.fromJson(_decodeObject(response.body));
  }

  Future<List<LegajoHistorialPorTipoItem>> getLegajoHistorialPorTipo({
    required String token,
  }) async {
    final response = await _safeGet(
      _uri('/me/legajo/historial-por-tipo'),
      headers: _headers(token: token),
      actionLabel: 'consultar historial por tipo',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el historial por tipo.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    final json = _decodeObject(response.body);
    final rawItems = json['items'];
    final items = <LegajoHistorialPorTipoItem>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map<String, dynamic>) {
          items.add(LegajoHistorialPorTipoItem.fromJson(raw));
        } else if (raw is Map) {
          items.add(
            LegajoHistorialPorTipoItem.fromJson(Map<String, dynamic>.from(raw)),
          );
        }
      }
    }
    return items;
  }

  Future<LegajoEventosAdminPermisosResponse> getLegajoEventosAdminPermisos({
    required String token,
  }) async {
    final response = await _safeGet(
      _uri('/me/legajo/eventos-admin/permisos'),
      headers: _headers(token: token),
      actionLabel: 'consultar permisos de carga de legajo',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo consultar permisos de legajo.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return LegajoEventosAdminPermisosResponse.fromJson(
      _decodeObject(response.body),
    );
  }

  Future<LegajoEventosAdminEmpleadosResult> getLegajoEventosAdminEmpleados({
    required String token,
    String? queryText,
    int page = 1,
    int per = 20,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'per_page': per.toString(),
      if (queryText != null && queryText.trim().isNotEmpty)
        'q': queryText.trim(),
    };
    final response = await _safeGet(
      _uri(
        '/me/legajo/eventos-admin/empleados',
      ).replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'buscar empleados para legajo',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron buscar empleados.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return LegajoEventosAdminEmpleadosResult.fromJson(
      _decodeObject(response.body),
    );
  }

  Future<LegajoEventosAdminTiposResponse> getLegajoEventosAdminTipos({
    required String token,
  }) async {
    final response = await _safeGet(
      _uri('/me/legajo/eventos-admin/tipos'),
      headers: _headers(token: token),
      actionLabel: 'consultar tipos mobile de legajo',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron obtener los tipos de evento.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return LegajoEventosAdminTiposResponse.fromJson(
      _decodeObject(response.body),
    );
  }

  Future<LegajoEventoItem> createLegajoEventoAdmin({
    required String token,
    required int empleadoId,
    required int tipoId,
    required String fechaEvento,
    String? fechaDesde,
    String? fechaHasta,
    String? titulo,
    required String descripcion,
    String? severidad,
    List<JustificacionAdjuntoUpload>? adjuntos,
  }) async {
    final body = <String, dynamic>{
      'empleado_id': empleadoId,
      'tipo_id': tipoId,
      'fecha_evento': fechaEvento,
      if (fechaDesde != null && fechaDesde.trim().isNotEmpty)
        'fecha_desde': fechaDesde.trim(),
      if (fechaHasta != null && fechaHasta.trim().isNotEmpty)
        'fecha_hasta': fechaHasta.trim(),
      if (titulo != null && titulo.trim().isNotEmpty) 'titulo': titulo.trim(),
      'descripcion': descripcion.trim(),
      if (severidad != null && severidad.trim().isNotEmpty)
        'severidad': severidad.trim(),
    };
    final normalizedAdjuntos = _normalizeJustificacionAdjuntos(adjuntos);
    final response = normalizedAdjuntos.isEmpty
        ? await _safePost(
            _uri('/me/legajo/eventos-admin'),
            headers: _headers(token: token),
            body: jsonEncode(body),
            actionLabel: 'crear evento de legajo',
          )
        : await _sendLegajoEventoAdminMultipart(
            token: token,
            actionLabel: 'crear evento de legajo',
            fields: body.map((key, value) => MapEntry(key, value.toString())),
            adjuntos: normalizedAdjuntos,
          );
    if (response.statusCode != 201) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo crear el evento de legajo.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    final json = _decodeObject(response.body);
    final evento = json['evento'];
    if (evento is Map<String, dynamic>) {
      return LegajoEventoItem.fromJson(evento);
    }
    if (evento is Map) {
      return LegajoEventoItem.fromJson(Map<String, dynamic>.from(evento));
    }
    return LegajoEventoItem.fromJson(json);
  }

  Future<http.Response> _sendLegajoEventoAdminMultipart({
    required String token,
    required String actionLabel,
    required Map<String, String> fields,
    required List<JustificacionAdjuntoUpload> adjuntos,
  }) {
    return _sendMultipartWithAuthRecovery(
      token: token,
      actionLabel: actionLabel,
      requestBuilder: (effectiveToken) async {
        final request = http.MultipartRequest(
          'POST',
          _uri('/me/legajo/eventos-admin'),
        );
        if (effectiveToken.isNotEmpty) {
          request.headers['Authorization'] = 'Bearer $effectiveToken';
        }
        request.fields.addAll(fields);
        for (final adjunto in adjuntos) {
          request.files.add(await _buildJustificacionMultipartFile(adjunto));
        }
        return request;
      },
    );
  }

  Future<GenerarQrResponse> generarQr({
    required String token,
    String accion = 'auto',
    String scope = 'empresa',
    String tipoMarca = 'jornada',
    int vigenciaSegundos = 2592000,
  }) async {
    final response = await _safePost(
      _uri('/me/qr'),
      headers: _headers(token: token),
      body: jsonEncode({
        'accion': accion,
        'scope': scope,
        'tipo_marca': tipoMarca,
        'vigencia_segundos': vigenciaSegundos,
      }),
      actionLabel: 'generar QR',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo generar el QR.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return GenerarQrResponse.fromJson(_decodeObject(response.body));
  }

  Future<HorarioActualResponse> getHorarioActual({
    required String token,
  }) async {
    final response = await _safeGet(
      _uri('/me/horarios-asignaciones/actual'),
      headers: _headers(token: token),
      actionLabel: 'consultar horario actual',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el horario actual.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return HorarioActualResponse.fromJson(_decodeObject(response.body));
  }

  Future<List<AsignacionHorario>> getHorarios({required String token}) async {
    final response = await _safeGet(
      _uri('/me/horarios-asignaciones'),
      headers: _headers(token: token),
      actionLabel: 'consultar horarios',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron obtener los horarios.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    final raw = jsonDecode(response.body);
    final list = raw is List ? raw : [];
    return [
      for (final item in list)
        if (item is Map<String, dynamic>)
          AsignacionHorario.fromJson(item)
        else if (item is Map)
          AsignacionHorario.fromJson(Map<String, dynamic>.from(item)),
    ];
  }

  Future<JustificacionItem> getJustificacion({
    required String token,
    required int id,
  }) async {
    final response = await _safeGet(
      _uri('/me/justificaciones/$id'),
      headers: _headers(token: token),
      actionLabel: 'consultar justificación',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener la justificación.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return JustificacionItem.fromJson(_decodeObject(response.body));
  }

  Future<JustificacionItem> updateJustificacion({
    required String token,
    required int id,
    String? motivo,
    String? fecha,
    String? fechaDesde,
    String? fechaHasta,
    int? asistenciaId,
    bool clearAsistencia = false,
    String? archivo,
    List<JustificacionAdjuntoUpload>? adjuntos,
  }) async {
    final normalizedAdjuntos = _normalizeJustificacionAdjuntos(adjuntos);
    final body = <String, dynamic>{};
    if (motivo != null) body['motivo'] = motivo.trim();
    if (fechaDesde != null && fechaDesde.trim().isNotEmpty) {
      body['fecha_desde'] = fechaDesde.trim();
    }
    if (fechaHasta != null && fechaHasta.trim().isNotEmpty) {
      body['fecha_hasta'] = fechaHasta.trim();
    }
    if (!body.containsKey('fecha_desde') &&
        fecha != null &&
        fecha.trim().isNotEmpty) {
      body['fecha'] = fecha.trim();
    }
    if (asistenciaId != null) {
      body['asistencia_id'] = asistenciaId;
    } else if (clearAsistencia) {
      body['asistencia_id'] = null;
    }
    if (archivo != null) {
      body['archivo'] = archivo.trim().isEmpty ? null : archivo.trim();
    }
    if (normalizedAdjuntos.isEmpty) {
      final response = await _safePut(
        _uri('/me/justificaciones/$id'),
        headers: _headers(token: token),
        body: jsonEncode(body),
        actionLabel: 'actualizar justificación',
      );
      if (response.statusCode != 200) {
        final error = _extractApiError(
          response,
          fallback: 'No se pudo actualizar la justificación.',
        );
        throw ApiException(
          message: error.message,
          statusCode: response.statusCode,
          code: error.code,
        );
      }
      return JustificacionItem.fromJson(_decodeObject(response.body));
    }

    final response = await _sendJustificacionMultipart(
      token: token,
      method: 'PUT',
      uri: _uri('/me/justificaciones/$id'),
      fields: <String, String>{
        if (motivo != null) 'motivo': motivo.trim(),
        if (fechaDesde != null && fechaDesde.trim().isNotEmpty)
          'fecha_desde': fechaDesde.trim(),
        if (fechaHasta != null && fechaHasta.trim().isNotEmpty)
          'fecha_hasta': fechaHasta.trim(),
        if (!((fechaDesde != null && fechaDesde.trim().isNotEmpty) ||
                (fechaHasta != null && fechaHasta.trim().isNotEmpty)) &&
            fecha != null &&
            fecha.trim().isNotEmpty)
          'fecha': fecha.trim(),
        if (asistenciaId != null) 'asistencia_id': asistenciaId.toString(),
        if (asistenciaId == null && clearAsistencia) 'asistencia_id': '',
        if (archivo != null) 'archivo': archivo.trim(),
      },
      adjuntos: normalizedAdjuntos,
      actionLabel: 'actualizar justificación',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo actualizar la justificación.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return JustificacionItem.fromJson(_decodeObject(response.body));
  }

  Future<List<JustificacionAdjuntoItem>> getJustificacionAdjuntos({
    required String token,
    required int id,
  }) async {
    final response = await _safeGet(
      _uri('/me/justificaciones/$id/adjuntos'),
      headers: _headers(token: token),
      actionLabel: 'consultar adjuntos de justificaciÃ³n',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron obtener los adjuntos.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    final json = _decodeObject(response.body);
    final rawItems = json['items'] is List ? json['items'] : json['adjuntos'];
    if (rawItems is! List) return const <JustificacionAdjuntoItem>[];
    return [
      for (final raw in rawItems)
        if (raw is Map)
          JustificacionAdjuntoItem.fromJson(Map<String, dynamic>.from(raw)),
    ];
  }

  Future<Uint8List> downloadJustificacionAdjunto({
    required String token,
    required int id,
    required int adjuntoId,
  }) async {
    final response = await _safeGet(
      _uri('/me/justificaciones/$id/adjuntos/$adjuntoId'),
      headers: _headers(token: token),
      actionLabel: 'descargar adjunto de justificación',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo descargar el adjunto.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return response.bodyBytes;
  }

  Future<void> deleteJustificacionAdjunto({
    required String token,
    required int id,
    required int adjuntoId,
  }) async {
    final response = await _safeDelete(
      _uri('/me/justificaciones/$id/adjuntos/$adjuntoId'),
      headers: _headers(token: token),
      actionLabel: 'eliminar adjunto de justificaciÃ³n',
    );
    if (response.statusCode != 200 && response.statusCode != 204) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo eliminar el adjunto.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
  }

  Future<void> marcarJustificacionVista({
    required String token,
    required int id,
  }) async {
    final response = await _safePost(
      _uri('/me/justificaciones/$id/marcar-vista'),
      headers: _headers(token: token),
      body: '{}',
      actionLabel: 'marcar justificaciÃ³n como vista',
    );
    if (response.statusCode != 200 && response.statusCode != 204) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo marcar la justificaciÃ³n como vista.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
  }

  Future<MarcasPageResult> getMarcas({
    required String token,
    int page = 1,
    int per = 20,
    String? desde,
    String? hasta,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'per_page': per.toString(),
    };
    final cleanDesde = desde?.trim();
    final cleanHasta = hasta?.trim();
    if (cleanDesde != null && cleanDesde.isNotEmpty) {
      query['desde'] = cleanDesde;
    }
    if (cleanHasta != null && cleanHasta.isNotEmpty) {
      query['hasta'] = cleanHasta;
    }

    final response = await _safeGet(
      _uri('/me/marcas').replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'consultar historial de marcas',
    );

    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener marcas.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        alertaFraude: error.alertaFraude,
        eventoId: error.eventoId,
        distanciaM: error.distanciaM,
        toleranciaM: error.toleranciaM,
        code: error.code,
        cooldownSegundosRestantes: error.cooldownSegundosRestantes,
      );
    }

    return MarcasPageResult.fromJson(_decodeObject(response.body));
  }

  Future<SecurityEventsPageResult> getEventosSeguridad({
    required String token,
    int page = 1,
    int per = 20,
    String? tipoEvento,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'per_page': per.toString(),
    };
    final cleanTipoEvento = tipoEvento?.trim();
    if (cleanTipoEvento != null && cleanTipoEvento.isNotEmpty) {
      query['tipo_evento'] = cleanTipoEvento;
    }

    final response = await _safeGet(
      _uri('/me/eventos-seguridad').replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'consultar eventos de seguridad',
    );

    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener eventos de seguridad.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        alertaFraude: error.alertaFraude,
        eventoId: error.eventoId,
        distanciaM: error.distanciaM,
        toleranciaM: error.toleranciaM,
        code: error.code,
        cooldownSegundosRestantes: error.cooldownSegundosRestantes,
      );
    }

    final json = _decodeObject(response.body);
    return SecurityEventsPageResult.fromJson(json);
  }

  /// Calidad de la ubicacion (contrato 1.54.0, opcional). El servidor rechaza
  /// la fichada entera si un valor esta fuera de rango, asi que solo se manda
  /// lo valido y el resto se omite: nunca hace fallar una fichada.
  static Map<String, Object> gpsQualityPayload({
    double? precisionM,
    bool? simulada,
    int? edadS,
  }) {
    return {
      if (precisionM != null &&
          precisionM.isFinite &&
          precisionM >= 0 &&
          precisionM <= 100000)
        'gps_precision_m': (precisionM * 10).round() / 10,
      if (simulada != null) 'gps_simulada': simulada,
      if (edadS != null && edadS >= 0 && edadS <= 604800) 'gps_edad_s': edadS,
    };
  }

  Future<FichadaResponse> registrarScanQr({
    required String token,
    required String qrToken,
    double? lat,
    double? lon,
    String? foto,
    DateTime? eventAt,
    double? gpsPrecisionM,
    bool? gpsSimulada,
    int? gpsEdadS,
  }) async {
    if (lat == null || lon == null) {
      throw ApiException(
        message: 'Latitud y longitud son obligatorias para fichar por QR.',
        statusCode: 400,
      );
    }
    final now = eventAt ?? DateTime.now();
    final payload = <String, dynamic>{
      'fecha': _formatDate(now),
      'hora': _formatTime(now),
      'qr_token': qrToken,
      'lat': lat,
      'lon': lon,
      ...gpsQualityPayload(
        precisionM: gpsPrecisionM,
        simulada: gpsSimulada,
        edadS: gpsEdadS,
      ),
    };
    if (foto != null && foto.trim().isNotEmpty) {
      payload['foto'] = foto;
    }
    return _postFichada(
      path: '/me/fichadas/scan',
      token: token,
      payload: payload,
      expectedStatus: const {200, 201},
    );
  }

  Future<ProfileUpdateResponse> updatePerfil({
    required String token,
    String? telefono,
    String? direccion,
    String? foto,
    bool? eliminarFoto,
  }) async {
    final payload = <String, dynamic>{};
    if (telefono != null) {
      payload['telefono'] = telefono;
    }
    if (direccion != null) {
      payload['direccion'] = direccion;
    }
    if (foto != null) {
      payload['foto'] = foto;
    }
    if (eliminarFoto != null) {
      payload['eliminar_foto'] = eliminarFoto;
    }

    final response = await _safePut(
      _uri('/me/perfil'),
      headers: _headers(token: token),
      body: jsonEncode(payload),
      actionLabel: 'actualizar perfil',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo actualizar el perfil.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        alertaFraude: error.alertaFraude,
        eventoId: error.eventoId,
        distanciaM: error.distanciaM,
        toleranciaM: error.toleranciaM,
        code: error.code,
        cooldownSegundosRestantes: error.cooldownSegundosRestantes,
      );
    }
    return ProfileUpdateResponse.fromJson(_decodeObject(response.body));
  }

  Future<ProfileUpdateResponse> updatePerfilConFotoFile({
    required String token,
    required String fotoPath,
    String? telefono,
    String? direccion,
  }) async {
    final response = await _sendMultipartWithAuthRecovery(
      token: token,
      actionLabel: 'subir foto de perfil',
      requestBuilder: (effectiveToken) async {
        final request = http.MultipartRequest('PUT', _uri('/me/perfil'));
        if (effectiveToken.isNotEmpty) {
          request.headers['Authorization'] = 'Bearer $effectiveToken';
        }
        if (telefono != null) {
          request.fields['telefono'] = telefono;
        }
        if (direccion != null) {
          request.fields['direccion'] = direccion;
        }
        request.files.add(
          await http.MultipartFile.fromPath('foto_file', fotoPath),
        );
        return request;
      },
    );

    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo actualizar el perfil.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        alertaFraude: error.alertaFraude,
        eventoId: error.eventoId,
        distanciaM: error.distanciaM,
        toleranciaM: error.toleranciaM,
        code: error.code,
        cooldownSegundosRestantes: error.cooldownSegundosRestantes,
      );
    }
    return ProfileUpdateResponse.fromJson(_decodeObject(response.body));
  }

  Future<void> deleteFotoPerfil({required String token}) async {
    final response = await _safeDelete(
      _uri('/me/perfil/foto'),
      headers: _headers(token: token),
      actionLabel: 'eliminar foto de perfil',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo eliminar la foto de perfil.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        alertaFraude: error.alertaFraude,
        eventoId: error.eventoId,
        distanciaM: error.distanciaM,
        toleranciaM: error.toleranciaM,
        code: error.code,
        cooldownSegundosRestantes: error.cooldownSegundosRestantes,
      );
    }
  }

  Future<void> updatePassword({
    required String token,
    required String passwordActual,
    required String passwordNueva,
  }) async {
    final response = await _safePut(
      _uri('/me/password'),
      headers: _headers(token: token),
      body: jsonEncode({
        'password_actual': passwordActual,
        'password_nueva': passwordNueva,
      }),
      actionLabel: 'actualizar password',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo actualizar la password.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        alertaFraude: error.alertaFraude,
        eventoId: error.eventoId,
        distanciaM: error.distanciaM,
        toleranciaM: error.toleranciaM,
        code: error.code,
        cooldownSegundosRestantes: error.cooldownSegundosRestantes,
      );
    }
  }

  // ─── Pedidos de Mercadería ──────────────────────────────────────────────────

  Future<PedidoMercaderiaResumenResponse> getPedidosMercaderiaResumen({
    required String token,
  }) async {
    final response = await _safeGet(
      _uri('/me/pedidos-mercaderia/resumen'),
      headers: _headers(token: token),
      actionLabel: 'consultar resumen de pedidos de mercadería',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el resumen de pedidos de mercadería.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return PedidoMercaderiaResumenResponse.fromJson(
      _decodeObject(response.body),
    );
  }

  Future<PedidoMercaderiaEstadoResponse> getPedidosMercaderiaEstado({
    required String token,
  }) async {
    final response = await _safeGet(
      _uri('/me/pedidos-mercaderia/estado'),
      headers: _headers(token: token),
      actionLabel: 'consultar estado de pedido de mercadería',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el estado de pedido de mercadería.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return PedidoMercaderiaEstadoResponse.fromJson(
      _decodeObject(response.body),
    );
  }

  Future<CatalogoPedidoMercaderiaPageResult> getPedidosMercaderiaArticulos({
    required String token,
    String? q,
    int page = 1,
    int per = 20,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'per_page': per.toString(),
    };
    if (q != null && q.trim().isNotEmpty) query['q'] = q.trim();
    final response = await _safeGet(
      _uri('/me/pedidos-mercaderia/articulos').replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'buscar artículos de mercadería',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el catálogo de artículos.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return CatalogoPedidoMercaderiaPageResult.fromJson(
      _decodeObject(response.body),
    );
  }

  Future<PedidosMercaderiaPageResult> getPedidosMercaderia({
    required String token,
    int page = 1,
    int per = 20,
    String? estado,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'per_page': per.toString(),
    };
    if (estado != null && estado.trim().isNotEmpty) {
      query['estado'] = estado.trim();
    }
    final response = await _safeGet(
      _uri('/me/pedidos-mercaderia').replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'consultar pedidos de mercadería',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron obtener los pedidos de mercadería.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return PedidosMercaderiaPageResult.fromJson(_decodeObject(response.body));
  }

  Future<PedidoMercaderiaItem> getPedidoMercaderia({
    required String token,
    required int id,
  }) async {
    final response = await _safeGet(
      _uri('/me/pedidos-mercaderia/$id'),
      headers: _headers(token: token),
      actionLabel: 'consultar pedido de mercadería',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el pedido de mercadería.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return PedidoMercaderiaItem.fromJson(_decodeObject(response.body));
  }

  Future<PedidoMercaderiaItem> createPedidoMercaderia({
    required String token,
    required List<PedidoMercaderiaLinea> items,
  }) async {
    final response = await _safePost(
      _uri('/me/pedidos-mercaderia'),
      headers: _headers(token: token),
      body: jsonEncode({
        'items': [
          for (final i in items)
            {
              'articulo_id': i.articuloId,
              'cantidad_bultos': i.cantidadBultos,
              'cantidad_unidades': i.cantidadUnidades,
            },
        ],
      }),
      actionLabel: 'crear pedido de mercadería',
    );
    if (response.statusCode != 200 && response.statusCode != 201) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo crear el pedido de mercadería.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return PedidoMercaderiaItem.fromJson(_decodeObject(response.body));
  }

  Future<PedidoMercaderiaItem> updatePedidoMercaderia({
    required String token,
    required int id,
    required List<PedidoMercaderiaLinea> items,
  }) async {
    final response = await _safePut(
      _uri('/me/pedidos-mercaderia/$id'),
      headers: _headers(token: token),
      body: jsonEncode({
        'items': [
          for (final i in items)
            {
              'articulo_id': i.articuloId,
              'cantidad_bultos': i.cantidadBultos,
              'cantidad_unidades': i.cantidadUnidades,
            },
        ],
      }),
      actionLabel: 'actualizar pedido de mercadería',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo actualizar el pedido de mercadería.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return PedidoMercaderiaItem.fromJson(_decodeObject(response.body));
  }

  Future<PedidoMercaderiaItem> cancelPedidoMercaderia({
    required String token,
    required int id,
  }) async {
    final response = await _safeDelete(
      _uri('/me/pedidos-mercaderia/$id'),
      headers: _headers(token: token),
      actionLabel: 'cancelar pedido de mercadería',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo cancelar el pedido de mercadería.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return PedidoMercaderiaItem.fromJson(_decodeObject(response.body));
  }

  // ─── Indice de compromiso (contrato 1.55.0) ──────────────────────────────────

  Future<CompromisoResponse> getCompromiso({
    required String token,
    int? anio,
  }) async {
    final query = <String, String>{if (anio != null) 'anio': '$anio'};
    final response = await _safeGet(
      _uri(
        '/me/compromiso',
      ).replace(queryParameters: query.isEmpty ? null : query),
      headers: _headers(token: token),
      actionLabel: 'obtener el índice de compromiso',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el índice de compromiso.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return CompromisoResponse.fromJson(_decodeObject(response.body));
  }

  // ─── KPIs Sectoriales ────────────────────────────────────────────────────────

  Future<KpisSectorialResponse> getKpisSector({
    required String token,
    int? anio,
  }) async {
    final query = <String, String>{if (anio != null) 'anio': '$anio'};
    final response = await _safeGet(
      _uri(
        '/me/kpis-sector',
      ).replace(queryParameters: query.isEmpty ? null : query),
      headers: _headers(token: token),
      actionLabel: 'obtener KPIs sectoriales',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron obtener los KPIs.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return KpisSectorialResponse.fromJson(_decodeObject(response.body));
  }

  Future<KpisSectorResumenResponse> getKpisSectorResumen({
    required String token,
    int? anio,
    int? limitMeses,
    bool includeSeries = false,
    int? seriesDias,
  }) async {
    final query = <String, String>{
      if (anio != null) 'anio': '$anio',
      if (limitMeses != null) 'limit_meses': '$limitMeses',
      if (includeSeries) 'include_series': 'true',
      if (seriesDias != null) 'series_dias': '$seriesDias',
    };
    final response = await _safeGet(
      _uri(
        '/me/kpis-sector/resumen',
      ).replace(queryParameters: query.isEmpty ? null : query),
      headers: _headers(token: token),
      actionLabel: 'obtener resumen de KPIs sectoriales',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron obtener las vistas de KPIs.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return KpisSectorResumenResponse.fromJson(_decodeObject(response.body));
  }

  Future<KpisSectorDiaResponse> getKpisSectorDia({
    required String token,
    required String fecha,
  }) async {
    final response = await _safeGet(
      _uri('/me/kpis-sector/dia').replace(queryParameters: {'fecha': fecha}),
      headers: _headers(token: token),
      actionLabel: 'obtener KPIs del día',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron obtener los KPIs del día.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return KpisSectorDiaResponse.fromJson(_decodeObject(response.body));
  }

  // ─── Horario esperado ────────────────────────────────────────────────────────

  Future<HorarioEsperadoResponse?> getHorarioEsperado({
    required String token,
    required String fecha,
  }) async {
    final query = {'fecha': fecha};
    final response = await _safeGet(
      _uri('/me/horario-esperado').replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'obtener horario esperado',
    );
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el horario esperado.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return HorarioEsperadoResponse.fromJson(_decodeObject(response.body));
  }

  // ─── Premios y concursos ─────────────────────────────────────────────────────

  Uri _feedbackUri(String path) => _rootUri('/api/v1/feedback$path');

  Uri _skapUri(String path) => _rootUri('/api/skap$path');

  Future<FeedbackDashboardResponse> getFeedbackDashboard({
    required String token,
  }) async {
    final response = await _safeGet(
      _feedbackUri('/dashboard'),
      headers: _headers(token: token),
      actionLabel: 'consultar dashboard de feedback',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el dashboard de feedback.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return FeedbackDashboardResponse.fromJson(_decodeObject(response.body));
  }

  Future<FeedbackMotivosResponse> getFeedbackMotivos({
    required String token,
  }) async {
    final response = await _safeGet(
      _feedbackUri('/motivos'),
      headers: _headers(token: token),
      actionLabel: 'consultar motivos de feedback',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron obtener los motivos de feedback.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return FeedbackMotivosResponse.fromJson(_decodeObject(response.body));
  }

  Future<FeedbackClientesResponse> getFeedbackClientes({
    required String token,
    String? q,
    int page = 1,
    int perPage = 20,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'per_page': perPage.toString(),
    };
    final cleanQuery = q?.trim();
    if (cleanQuery != null && cleanQuery.isNotEmpty) {
      query['q'] = cleanQuery;
    }
    final response = await _safeGet(
      _feedbackUri('/clientes').replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'consultar clientes de feedback',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron obtener los clientes de feedback.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return FeedbackClientesResponse.fromJson(_decodeObject(response.body));
  }

  Future<FeedbackListResponse> getFeedbackHistorial({
    required String token,
    int page = 1,
    int perPage = 20,
    String? estado,
    String? q,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'per_page': perPage.toString(),
    };
    final cleanEstado = estado?.trim();
    if (cleanEstado != null && cleanEstado.isNotEmpty) {
      query['estado'] = cleanEstado;
    }
    final cleanQuery = q?.trim();
    if (cleanQuery != null && cleanQuery.isNotEmpty) {
      query['q'] = cleanQuery;
    }
    final response = await _safeGet(
      _feedbackUri('/historial').replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'consultar historial de feedback',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el historial de feedback.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return FeedbackListResponse.fromJson(_decodeObject(response.body));
  }

  Future<FeedbackListResponse> getFeedbackBandeja({
    required String token,
    int page = 1,
    int perPage = 20,
    String? estado,
    String? q,
  }) async {
    final query = <String, String>{
      'page': page.toString(),
      'per_page': perPage.toString(),
    };
    final cleanEstado = estado?.trim();
    if (cleanEstado != null && cleanEstado.isNotEmpty) {
      query['estado'] = cleanEstado;
    }
    final cleanQuery = q?.trim();
    if (cleanQuery != null && cleanQuery.isNotEmpty) {
      query['q'] = cleanQuery;
    }
    final response = await _safeGet(
      _feedbackUri('/bandeja').replace(queryParameters: query),
      headers: _headers(token: token),
      actionLabel: 'consultar bandeja de feedback',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener la bandeja de feedback.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return FeedbackListResponse.fromJson(_decodeObject(response.body));
  }

  Future<FeedbackItem> getFeedbackDetail({
    required String token,
    required int feedbackId,
  }) async {
    final response = await _safeGet(
      _feedbackUri('/$feedbackId'),
      headers: _headers(token: token),
      actionLabel: 'consultar detalle de feedback',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el feedback.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return FeedbackDetailResponse.fromJson(
      _decodeObject(response.body),
    ).feedback;
  }

  Future<FeedbackItem> createFeedback({
    required String token,
    required int clienteId,
    required int motivoId,
    required String descripcion,
    String? evidenciaPath,
    Uint8List? evidenciaBytes,
    String? evidenciaFilename,
  }) async {
    final hasEvidence =
        (evidenciaPath?.trim().isNotEmpty ?? false) ||
        (evidenciaBytes != null && evidenciaBytes.isNotEmpty);
    final response = hasEvidence
        ? await _sendFeedbackMultipart(
            token: token,
            clienteId: clienteId,
            motivoId: motivoId,
            descripcion: descripcion,
            evidenciaPath: evidenciaPath,
            evidenciaBytes: evidenciaBytes,
            evidenciaFilename: evidenciaFilename,
          )
        : await _safePost(
            _feedbackUri(''),
            headers: _headers(token: token),
            body: jsonEncode({
              'cliente_id': clienteId,
              'motivo_id': motivoId,
              if (descripcion.trim().isNotEmpty)
                'descripcion': descripcion.trim(),
            }),
            actionLabel: 'crear feedback',
          );
    if (response.statusCode != 200 && response.statusCode != 201) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo crear el feedback.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return FeedbackMutationResponse.fromJson(
      _decodeObject(response.body),
    ).feedback;
  }

  Future<http.Response> _sendFeedbackMultipart({
    required String token,
    required int clienteId,
    required int motivoId,
    required String descripcion,
    String? evidenciaPath,
    Uint8List? evidenciaBytes,
    String? evidenciaFilename,
  }) {
    return _sendMultipartWithAuthRecovery(
      token: token,
      actionLabel: 'crear feedback',
      requestBuilder: (effectiveToken) async {
        final request = http.MultipartRequest('POST', _feedbackUri(''));
        if (effectiveToken.isNotEmpty) {
          request.headers['Authorization'] = 'Bearer $effectiveToken';
        }
        request.fields.addAll({
          'cliente_id': clienteId.toString(),
          'motivo_id': motivoId.toString(),
          if (descripcion.trim().isNotEmpty) 'descripcion': descripcion.trim(),
        });
        request.files.add(
          await _buildFeedbackEvidenceMultipartFile(
            path: evidenciaPath,
            bytes: evidenciaBytes,
            filename: evidenciaFilename,
          ),
        );
        return request;
      },
    );
  }

  Future<FeedbackItem> takeFeedback({
    required String token,
    required int feedbackId,
  }) async {
    final response = await _safePost(
      _feedbackUri('/$feedbackId/tomar'),
      headers: _headers(token: token),
      body: jsonEncode(<String, dynamic>{}),
      actionLabel: 'tomar feedback',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo tomar el feedback.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return FeedbackMutationResponse.fromJson(
      _decodeObject(response.body),
    ).feedback;
  }

  Future<FeedbackItem> resolveFeedback({
    required String token,
    required int feedbackId,
    required String resolucionDescripcion,
  }) async {
    final response = await _safePost(
      _feedbackUri('/$feedbackId/resolver'),
      headers: _headers(token: token),
      body: jsonEncode({
        'resolucion_descripcion': resolucionDescripcion.trim(),
      }),
      actionLabel: 'resolver feedback',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo resolver el feedback.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return FeedbackMutationResponse.fromJson(
      _decodeObject(response.body),
    ).feedback;
  }

  Future<SkapPreguntasResponse> getSkapPreguntas({
    required String token,
    int? sectorId,
    int? empleadoId,
    String? categoria,
    bool? activo,
  }) async {
    final query = <String, String>{};
    if (sectorId != null) query['sector_id'] = sectorId.toString();
    if (empleadoId != null) query['empleado_id'] = empleadoId.toString();
    final cleanCategoria = categoria?.trim();
    if (cleanCategoria != null && cleanCategoria.isNotEmpty) {
      query['categoria'] = cleanCategoria;
    }
    if (activo != null) {
      query['activo'] = activo ? '1' : '0';
    }
    final response = await _safeGet(
      _skapUri(
        '/preguntas',
      ).replace(queryParameters: query.isEmpty ? null : query),
      headers: _headers(token: token),
      actionLabel: 'consultar preguntas SKAP',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron obtener las preguntas SKAP.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return SkapPreguntasResponse.fromJson(_decodeObject(response.body));
  }

  Future<SkapEvaluacionResponse> getSkapEvaluacion({
    required String token,
    required int evaluacionId,
  }) async {
    final response = await _safeGet(
      _skapUri('/evaluacion/$evaluacionId'),
      headers: _headers(token: token),
      actionLabel: 'consultar evaluacion SKAP',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener la evaluacion SKAP.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return SkapEvaluacionResponse.fromJson(_decodeObject(response.body));
  }

  Future<SkapMiDesarrolloResponse> getSkapMiDesarrollo({
    required String token,
    int? anio,
  }) async {
    final query = <String, String>{};
    if (anio != null) query['anio'] = anio.toString();
    final response = await _safeGet(
      _skapUri(
        '/mi_desarrollo',
      ).replace(queryParameters: query.isEmpty ? null : query),
      headers: _headers(token: token),
      actionLabel: 'consultar mi desarrollo SKAP',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener mi desarrollo SKAP.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return SkapMiDesarrolloResponse.fromJson(_decodeObject(response.body));
  }

  /// The backend derives the employee from the token; no employee ID is accepted.
  Future<List<Map<String, dynamic>>> getSkapMatrices({
    required String token,
    int? anio,
  }) async {
    final data = await _getSkapMatrizData(
      anio == null ? '/matrices' : '/matrices?anio=$anio',
      token,
    );
    return (data['items'] as List? ?? const [])
        .map((item) => Map<String, dynamic>.from(item as Map))
        .toList();
  }

  Future<Map<String, dynamic>> getSkapMatriz({
    required String token,
    required int id,
  }) => _getSkapMatrizData('/matrices/$id', token);

  Future<Map<String, dynamic>> _getSkapMatrizData(
    String path,
    String token,
  ) async {
    final response = await _safeGet(
      _skapUri(path),
      headers: _headers(token: token),
      actionLabel: 'consultar mis evaluaciones',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo consultar la evaluación.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return Map<String, dynamic>.from(
      _decodeObject(response.body)['data'] as Map,
    );
  }

  Future<SkapRankingResponse> getSkapRanking({
    required String token,
    int? anio,
  }) async {
    final query = <String, String>{};
    if (anio != null) query['anio'] = anio.toString();
    final response = await _safeGet(
      _skapUri(
        '/ranking',
      ).replace(queryParameters: query.isEmpty ? null : query),
      headers: _headers(token: token),
      actionLabel: 'consultar ranking SKAP',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el ranking SKAP.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return SkapRankingResponse.fromJson(_decodeObject(response.body));
  }

  Future<SkapPlanesResponse> getSkapPlanes({
    required String token,
    int? anio,
  }) async {
    final query = <String, String>{};
    if (anio != null) query['anio'] = anio.toString();
    final response = await _safeGet(
      _skapUri(
        '/planes',
      ).replace(queryParameters: query.isEmpty ? null : query),
      headers: _headers(token: token),
      actionLabel: 'consultar planes SKAP',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron obtener los planes SKAP.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return SkapPlanesResponse.fromJson(_decodeObject(response.body));
  }

  Future<SkapPlanesResponse> updateSkapPlan({
    required String token,
    required int evaluacionId,
    required List<SkapPlanActionInput> acciones,
  }) async {
    final response = await _safePost(
      _skapUri('/planes'),
      headers: _headers(token: token),
      body: jsonEncode(<String, dynamic>{
        'evaluacion_id': evaluacionId,
        'acciones': acciones.map((item) => item.toJson()).toList(),
      }),
      actionLabel: 'actualizar plan SKAP',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo actualizar el plan SKAP.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    final decoded = _decodeObject(response.body);
    if (decoded['data'] is Map && (decoded['data'] as Map)['plan'] is Map) {
      final data = Map<String, dynamic>.from(decoded['data'] as Map);
      return SkapPlanesResponse.fromJson({
        'data': {
          'total': 1,
          'items': [data['plan']],
          'current': data['plan'],
        },
      });
    }
    return SkapPlanesResponse.fromJson(decoded);
  }

  Future<PremiosResponse> getPremios({required String token, int? anio}) async {
    final query = <String, String>{if (anio != null) 'anio': '$anio'};
    final response = await _safeGet(
      _uri(
        '/me/premios',
      ).replace(queryParameters: query.isEmpty ? null : query),
      headers: _headers(token: token),
      actionLabel: 'obtener premios',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudieron obtener los premios.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return PremiosResponse.fromJson(_decodeObject(response.body));
  }

  void dispose() {
    _httpClient.close();
  }

  Future<FichadaResponse> _postFichada({
    required String path,
    required String token,
    required Map<String, dynamic> payload,
    required Set<int> expectedStatus,
  }) async {
    final response = await _safePost(
      _uri(path),
      headers: _headers(token: token),
      body: jsonEncode(payload),
      actionLabel: 'registrar la fichada',
    );

    if (!expectedStatus.contains(response.statusCode)) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo registrar la fichada.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        alertaFraude: error.alertaFraude,
        eventoId: error.eventoId,
        distanciaM: error.distanciaM,
        toleranciaM: error.toleranciaM,
        code: error.code,
        cooldownSegundosRestantes: error.cooldownSegundosRestantes,
      );
    }

    final json = _decodeObject(response.body);
    return FichadaResponse.fromJson(json);
  }

  // ─── Trivia Operativa ───────────────────────────────────────────────────────

  Uri _triviaUri(String path) => _rootUri('/api/v1/trivia$path');

  Future<TriviaEstadoResponse> getTriviaEstado({required String token}) async {
    final response = await _safeGet(
      _triviaUri('/estado'),
      headers: _headers(token: token),
      actionLabel: 'consultar estado de trivia',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo consultar la trivia.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return TriviaEstadoResponse.fromJson(_decodeObject(response.body));
  }

  Future<TriviaInfo> getTriviaActiva({required String token}) async {
    final response = await _safeGet(
      _triviaUri('/activa'),
      headers: _headers(token: token),
      actionLabel: 'consultar trivia activa',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No hay trivia activa.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    final json = _decodeObject(response.body);
    final raw = json['data'];
    final data = raw is Map ? Map<String, dynamic>.from(raw) : json;
    return TriviaInfo.fromJson(data);
  }

  Future<TriviaIniciarResponse> iniciarTrivia({required String token}) async {
    final response = await _safePost(
      _triviaUri('/iniciar'),
      headers: _headers(token: token),
      body: jsonEncode(<String, dynamic>{}),
      actionLabel: 'iniciar trivia',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo iniciar la trivia.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return TriviaIniciarResponse.fromJson(_decodeObject(response.body));
  }

  Future<TriviaFinalizarResponse> finalizarTrivia({
    required String token,
    required int triviaId,
    required List<TriviaRespuestaEnvio> respuestas,
  }) async {
    final response = await _safePost(
      _triviaUri('/finalizar'),
      headers: _headers(token: token),
      body: jsonEncode({
        'trivia_id': triviaId,
        'respuestas': respuestas.map((r) => r.toJson()).toList(),
      }),
      actionLabel: 'finalizar trivia',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo finalizar la trivia.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return TriviaFinalizarResponse.fromJson(_decodeObject(response.body));
  }

  Future<TriviaRankingResponse> getRankingTrivia({
    required String token,
    required int triviaId,
  }) async {
    final response = await _safeGet(
      _triviaUri('/ranking/$triviaId'),
      headers: _headers(token: token),
      actionLabel: 'consultar ranking de trivia',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el ranking.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return TriviaRankingResponse.fromJson(_decodeObject(response.body));
  }

  Future<TriviaHistorialResponse> getHistorialTrivia({
    required String token,
    int page = 1,
    int perPage = 10,
  }) async {
    final uri = _triviaUri('/historial').replace(
      queryParameters: {
        'page': page.toString(),
        'per_page': perPage.toString(),
      },
    );
    final response = await _safeGet(
      uri,
      headers: _headers(token: token),
      actionLabel: 'consultar historial de trivias',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el historial.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return TriviaHistorialResponse.fromJson(_decodeObject(response.body));
  }

  Future<List<TriviaMyHistorialItem>> getMiHistorialTrivia({
    required String token,
  }) async {
    final response = await _safeGet(
      _triviaUri('/mi-historial'),
      headers: _headers(token: token),
      actionLabel: 'consultar mi historial de trivias',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener tu historial.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    final json = _decodeObject(response.body);
    final rawData = json['data'];
    final items = <TriviaMyHistorialItem>[];
    if (rawData is List) {
      for (final item in rawData) {
        if (item is Map) {
          items.add(
            TriviaMyHistorialItem.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }
    return items;
  }

  Future<TriviaGanadorResponse> getGanadorTrivia({
    required String token,
    required int triviaId,
  }) async {
    final response = await _safeGet(
      _triviaUri('/ganador/$triviaId'),
      headers: _headers(token: token),
      actionLabel: 'consultar ganador de trivia',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el ganador.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return TriviaGanadorResponse.fromJson(_decodeObject(response.body));
  }

  Future<TriviaRankingAnualResponse> getRankingAnual({
    required String token,
    required int anio,
  }) async {
    final response = await _safeGet(
      _triviaUri('/ranking-anual/$anio'),
      headers: _headers(token: token),
      actionLabel: 'consultar ranking anual de trivia',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el ranking anual.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return TriviaRankingAnualResponse.fromJson(_decodeObject(response.body));
  }

  Future<TriviaGanadorAnualResponse> getGanadorAnual({
    required String token,
    required int anio,
  }) async {
    final response = await _safeGet(
      _triviaUri('/ganador-anual/$anio'),
      headers: _headers(token: token),
      actionLabel: 'consultar ganador anual de trivia',
    );
    if (response.statusCode != 200) {
      final error = _extractApiError(
        response,
        fallback: 'No se pudo obtener el ganador anual.',
      );
      throw ApiException(
        message: error.message,
        statusCode: response.statusCode,
        code: error.code,
      );
    }
    return TriviaGanadorAnualResponse.fromJson(_decodeObject(response.body));
  }

  Future<List<TriviaNotificacion>> getTriviaNotificaciones({
    required String token,
  }) async {
    final response = await _safeGet(
      _triviaUri('/notificaciones'),
      headers: _headers(token: token),
      actionLabel: 'consultar notificaciones de trivia',
    );
    if (response.statusCode != 200) {
      throw ApiException(
        message: _extractApiError(
          response,
          fallback: 'No se pudieron cargar las notificaciones.',
        ).message,
        statusCode: response.statusCode,
      );
    }
    final json = _decodeObject(response.body);
    final rawData = json['data'];
    final items = <TriviaNotificacion>[];
    if (rawData is List) {
      for (final item in rawData) {
        if (item is Map) {
          items.add(
            TriviaNotificacion.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }
    return items;
  }

  Future<void> marcarNotificacionTriviaLeida({
    required String token,
    required int notifId,
  }) async {
    final response = await _safePost(
      _triviaUri('/notificaciones/$notifId/leer'),
      headers: _headers(token: token),
      body: jsonEncode(<String, dynamic>{}),
      actionLabel: 'marcar notificación leída',
    );
    _checkTriviaNotificationResponse(response);
  }

  Future<void> marcarTodasNotificacionesTriviaLeidas({
    required String token,
  }) async {
    final response = await _safePost(
      _triviaUri('/notificaciones/leer-todas'),
      headers: _headers(token: token),
      body: jsonEncode(<String, dynamic>{}),
      actionLabel: 'marcar todas las notificaciones leídas',
    );
    _checkTriviaNotificationResponse(response);
  }

  void _checkTriviaNotificationResponse(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) return;
    throw ApiException(
      message: _extractApiError(
        response,
        fallback: 'No se pudo marcar la notificación como leída.',
      ).message,
      statusCode: response.statusCode,
    );
  }

  /// Envía la calificación de la app del empleado autenticado.
  /// Devuelve `true` si se guardó (201) o ya estaba registrada (409).
  /// Devuelve `false` ante error de validación u otro fallo.
  Future<bool> calificarApp({
    required String token,
    required int puntuacion,
    String? comentario,
    String? pantalla,
    String? versionApp,
  }) async {
    try {
      final response = await _safePost(
        _uri('/calificar-app'),
        headers: _headers(token: token),
        body: jsonEncode({
          'puntuacion': puntuacion,
          if (comentario != null && comentario.isNotEmpty)
            'comentario': comentario,
          if (pantalla != null && pantalla.isNotEmpty) 'pantalla': pantalla,
          if (versionApp != null && versionApp.isNotEmpty)
            'version_app': versionApp,
        }),
        actionLabel: 'calificar app',
      );
      return response.statusCode == 201 || response.statusCode == 409;
    } catch (_) {
      return false;
    }
  }

  // ─────────────────────────────────────────────────────────────────────────────

  Uri _uri(String path) {
    final normalizedBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final fullBase = normalizedBase.endsWith(_normalizedMobileApiPrefix)
        ? normalizedBase
        : '$normalizedBase$_normalizedMobileApiPrefix';
    return Uri.parse('$fullBase$path');
  }

  Uri _rootUri(String path) {
    final normalizedBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final rootBase = normalizedBase.endsWith(_normalizedMobileApiPrefix)
        ? normalizedBase.substring(
            0,
            normalizedBase.length - _normalizedMobileApiPrefix.length,
          )
        : normalizedBase;
    return Uri.parse('$rootBase$path');
  }

  String get _normalizedMobileApiPrefix {
    final trimmed = mobileApiPrefix.trim();
    if (trimmed.isEmpty) {
      return '/api/v1/mobile';
    }
    final withLeadingSlash = trimmed.startsWith('/') ? trimmed : '/$trimmed';
    if (withLeadingSlash.length > 1 && withLeadingSlash.endsWith('/')) {
      return withLeadingSlash.substring(0, withLeadingSlash.length - 1);
    }
    return withLeadingSlash;
  }

  static const _sessionExpiredMessage =
      'Tu sesión expiró. Volvé a iniciar sesión para continuar.';
  static const _technicalAuthErrors = {
    'authorization bearer requerido',
    'sesion invalida o expirada.',
  };

  String _resolveToken(String? token) {
    final provider = _tokenProvider;
    final fallback = token?.trim() ?? '';
    if (provider != null) {
      final current = provider.call()?.trim() ?? '';
      // Si el provider quedó vacío (p. ej. refresh fallido en segundo plano),
      // usar el token que recibió la pantalla en lugar de enviar "Bearer ".
      return current.isNotEmpty ? current : fallback;
    }
    return fallback;
  }

  Map<String, String> _headers({String? token}) {
    final effectiveToken = _resolveToken(token);
    return {
      'Content-Type': 'application/json',
      if (effectiveToken.isNotEmpty) 'Authorization': 'Bearer $effectiveToken',
    };
  }

  Map<String, dynamic> _decodeObject(String body) {
    if (body.isEmpty) {
      return <String, dynamic>{};
    }
    final decoded = jsonDecode(body);
    if (decoded is Map<String, dynamic>) {
      return decoded;
    }
    if (decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    }
    return <String, dynamic>{};
  }

  Future<http.Response> _safePost(
    Uri uri, {
    required Map<String, String> headers,
    required String body,
    required String actionLabel,
    bool allowAuthRecovery = true,
  }) async {
    try {
      final response = await _httpClient
          .post(uri, headers: headers, body: body)
          .timeout(const Duration(seconds: 15));
      return await _recoverUnauthorized(
        response: response,
        headers: headers,
        allowAuthRecovery: allowAuthRecovery,
        sender: (nextHeaders) =>
            _httpClient.post(uri, headers: nextHeaders, body: body),
      );
    } on TimeoutException {
      throw ApiException(
        message:
            'Tiempo de espera agotado al $actionLabel. Verificá tu conexión a internet.',
      );
    } on http.ClientException {
      throw ApiException(
        message:
            'No se pudo conectar al servidor para $actionLabel. Verificá tu conexión a internet.',
      );
    } catch (e, stack) {
      _log.warning('Error inesperado al $actionLabel', e, stack);
      throw ApiException(message: 'Error de conexión al $actionLabel.');
    }
  }

  Future<http.Response> _safeGet(
    Uri uri, {
    required Map<String, String> headers,
    required String actionLabel,
    bool allowAuthRecovery = true,
  }) async {
    try {
      final response = await _httpClient
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 15));
      return await _recoverUnauthorized(
        response: response,
        headers: headers,
        allowAuthRecovery: allowAuthRecovery,
        sender: (nextHeaders) => _httpClient.get(uri, headers: nextHeaders),
      );
    } on TimeoutException {
      throw ApiException(
        message:
            'Tiempo de espera agotado al $actionLabel. Verificá tu conexión a internet.',
      );
    } on http.ClientException {
      throw ApiException(
        message:
            'No se pudo conectar al servidor para $actionLabel. Verificá tu conexión a internet.',
      );
    } catch (e, stack) {
      _log.warning('Error inesperado al $actionLabel', e, stack);
      throw ApiException(message: 'Error de conexión al $actionLabel.');
    }
  }

  Future<http.Response> _safePut(
    Uri uri, {
    required Map<String, String> headers,
    required String body,
    required String actionLabel,
    bool allowAuthRecovery = true,
  }) async {
    try {
      final response = await _httpClient
          .put(uri, headers: headers, body: body)
          .timeout(const Duration(seconds: 15));
      return await _recoverUnauthorized(
        response: response,
        headers: headers,
        allowAuthRecovery: allowAuthRecovery,
        sender: (nextHeaders) =>
            _httpClient.put(uri, headers: nextHeaders, body: body),
      );
    } on TimeoutException {
      throw ApiException(
        message:
            'Tiempo de espera agotado al $actionLabel. Verificá tu conexión a internet.',
      );
    } on http.ClientException {
      throw ApiException(
        message:
            'No se pudo conectar al servidor para $actionLabel. Verificá tu conexión a internet.',
      );
    } catch (e, stack) {
      _log.warning('Error inesperado al $actionLabel', e, stack);
      throw ApiException(message: 'Error de conexión al $actionLabel.');
    }
  }

  Future<http.Response> _safeDelete(
    Uri uri, {
    required Map<String, String> headers,
    required String actionLabel,
    Object? body,
    bool allowAuthRecovery = true,
  }) async {
    try {
      final response = await _httpClient
          .delete(uri, headers: headers, body: body)
          .timeout(const Duration(seconds: 15));
      return await _recoverUnauthorized(
        response: response,
        headers: headers,
        allowAuthRecovery: allowAuthRecovery,
        sender: (nextHeaders) =>
            _httpClient.delete(uri, headers: nextHeaders, body: body),
      );
    } on TimeoutException {
      throw ApiException(
        message:
            'Tiempo de espera agotado al $actionLabel. Verificá tu conexión a internet.',
      );
    } on http.ClientException {
      throw ApiException(
        message:
            'No se pudo conectar al servidor para $actionLabel. Verificá tu conexión a internet.',
      );
    } catch (e, stack) {
      _log.warning('Error inesperado al $actionLabel', e, stack);
      throw ApiException(message: 'Error de conexión al $actionLabel.');
    }
  }

  Future<http.Response> _recoverUnauthorized({
    required http.Response response,
    required Map<String, String> headers,
    required bool allowAuthRecovery,
    required Future<http.Response> Function(Map<String, String> headers) sender,
  }) async {
    // Un 403 es una denegacion de negocio/permisos con un token valido.
    // Solo un 401 indica que corresponde renovar la autenticacion.
    if (!allowAuthRecovery || response.statusCode != 401) {
      return response;
    }
    final authHeader = headers['Authorization'] ?? '';
    if (!authHeader.startsWith('Bearer ')) {
      return response;
    }
    final expiredToken = authHeader.substring('Bearer '.length).trim();
    if (expiredToken.isEmpty) {
      return response;
    }
    final refreshHandler = _onUnauthorizedRefresh;
    if (refreshHandler == null) {
      final unauthorizedHandler = _onUnauthorized;
      if (unauthorizedHandler != null) {
        await unauthorizedHandler();
      }
      return response;
    }
    try {
      final nextToken = await refreshHandler(expiredToken);
      if (nextToken == null || nextToken.trim().isEmpty) {
        final unauthorizedHandler = _onUnauthorized;
        if (unauthorizedHandler != null) {
          await unauthorizedHandler();
        }
        return response;
      }
      final nextHeaders = Map<String, String>.from(headers);
      nextHeaders['Authorization'] = 'Bearer ${nextToken.trim()}';
      final retried = await sender(
        nextHeaders,
      ).timeout(const Duration(seconds: 15));
      if (retried.statusCode == 401 && _onUnauthorized != null) {
        await _onUnauthorized!.call();
      }
      return retried;
    } catch (e) {
      _log.debug('Error en reintento de auth recovery: $e');
      return response;
    }
  }

  Future<http.StreamedResponse> _safeSendMultipart(
    http.MultipartRequest request, {
    required String actionLabel,
  }) async {
    try {
      return await _httpClient
          .send(request)
          .timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw ApiException(
        message:
            'Tiempo de espera agotado al $actionLabel. Verificá tu conexión a internet.',
      );
    } on http.ClientException {
      throw ApiException(
        message:
            'No se pudo conectar al servidor para $actionLabel. Verificá tu conexión a internet.',
      );
    } catch (e, stack) {
      _log.warning('Error inesperado al $actionLabel', e, stack);
      throw ApiException(message: 'Error de conexión al $actionLabel.');
    }
  }

  Future<http.Response> _sendJustificacionMultipart({
    required String token,
    required String actionLabel,
    required String method,
    required Uri uri,
    required Map<String, String> fields,
    required List<JustificacionAdjuntoUpload> adjuntos,
  }) {
    return _sendMultipartWithAuthRecovery(
      token: token,
      actionLabel: actionLabel,
      requestBuilder: (effectiveToken) async {
        final request = http.MultipartRequest(method, uri);
        if (effectiveToken.isNotEmpty) {
          request.headers['Authorization'] = 'Bearer $effectiveToken';
        }
        request.fields.addAll(fields);
        for (final adjunto in adjuntos) {
          request.files.add(await _buildJustificacionMultipartFile(adjunto));
        }
        return request;
      },
    );
  }

  Future<http.MultipartFile> _buildJustificacionMultipartFile(
    JustificacionAdjuntoUpload adjunto,
  ) async {
    final uploadFilename = _sanitizeJustificacionFilename(adjunto.filename);
    final contentType = _contentTypeForJustificacionFilename(uploadFilename);
    final path = adjunto.path?.trim();
    if (path != null && path.isNotEmpty) {
      return http.MultipartFile.fromPath(
        'adjuntos',
        path,
        filename: uploadFilename,
        contentType: contentType,
      );
    }
    final bytes = adjunto.bytes;
    if (bytes != null && bytes.isNotEmpty) {
      return http.MultipartFile.fromBytes(
        'adjuntos',
        bytes,
        filename: uploadFilename,
        contentType: contentType,
      );
    }
    throw ArgumentError('El adjunto no tiene path ni bytes.');
  }

  Future<http.MultipartFile> _buildFeedbackEvidenceMultipartFile({
    String? path,
    Uint8List? bytes,
    String? filename,
  }) async {
    final uploadFilename = _sanitizeFeedbackEvidenceFilename(
      filename ?? path ?? 'evidencia.jpg',
    );
    final contentType = _contentTypeForFeedbackEvidenceFilename(uploadFilename);
    final cleanPath = path?.trim();
    if (cleanPath != null && cleanPath.isNotEmpty) {
      return http.MultipartFile.fromPath(
        'foto',
        cleanPath,
        filename: uploadFilename,
        contentType: contentType,
      );
    }
    if (bytes != null && bytes.isNotEmpty) {
      return http.MultipartFile.fromBytes(
        'foto',
        bytes,
        filename: uploadFilename,
        contentType: contentType,
      );
    }
    throw ArgumentError('La evidencia no tiene path ni bytes.');
  }

  String _sanitizeFeedbackEvidenceFilename(String rawName) {
    final cleaned = rawName.trim().replaceAll(RegExp(r'[\\/]+'), ' ');
    final fallbackName = cleaned.isEmpty ? 'evidencia.jpg' : cleaned;

    var base = fallbackName;
    var ext = 'jpg';
    final dot = fallbackName.lastIndexOf('.');
    if (dot > 0 && dot < fallbackName.length - 1) {
      base = fallbackName.substring(0, dot);
      ext = fallbackName.substring(dot + 1);
    }

    final safeBase = base
        .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final safeExt = ext.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final finalBase = safeBase.isEmpty ? 'evidencia' : safeBase;
    final finalExt = switch (safeExt) {
      'jpg' || 'jpeg' || 'png' || 'webp' => safeExt,
      _ => 'jpg',
    };
    return '$finalBase.$finalExt';
  }

  http.MediaType _contentTypeForFeedbackEvidenceFilename(String filename) {
    final extension = filename.split('.').last.trim().toLowerCase();
    return switch (extension) {
      'png' => http.MediaType('image', 'png'),
      'webp' => http.MediaType('image', 'webp'),
      _ => http.MediaType('image', 'jpeg'),
    };
  }

  String _sanitizeJustificacionFilename(String rawName) {
    final cleaned = rawName.trim().replaceAll(RegExp(r'[\\/]+'), ' ');
    if (cleaned.isEmpty) {
      return 'adjunto.jpg';
    }

    var base = cleaned;
    var ext = 'jpg';
    final dot = cleaned.lastIndexOf('.');
    if (dot > 0 && dot < cleaned.length - 1) {
      base = cleaned.substring(0, dot);
      ext = cleaned.substring(dot + 1);
    }

    final safeBase = base
        .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '_')
        .replaceAll(RegExp(r'_+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final safeExt = ext.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final finalBase = safeBase.isEmpty ? 'adjunto' : safeBase;
    final finalExt = safeExt.isEmpty || safeExt.length > 6 ? 'jpg' : safeExt;
    return '$finalBase.$finalExt';
  }

  http.MediaType? _contentTypeForJustificacionFilename(String filename) {
    final extension = filename.split('.').last.trim().toLowerCase();
    return switch (extension) {
      'jpg' || 'jpeg' => http.MediaType('image', 'jpeg'),
      'png' => http.MediaType('image', 'png'),
      'webp' => http.MediaType('image', 'webp'),
      'gif' => http.MediaType('image', 'gif'),
      'bmp' => http.MediaType('image', 'bmp'),
      'pdf' => http.MediaType('application', 'pdf'),
      _ => null,
    };
  }

  List<JustificacionAdjuntoUpload> _normalizeJustificacionAdjuntos(
    List<JustificacionAdjuntoUpload>? adjuntos,
  ) {
    if (adjuntos == null || adjuntos.isEmpty) {
      return const <JustificacionAdjuntoUpload>[];
    }
    final cleaned = <JustificacionAdjuntoUpload>[];
    for (final adjunto in adjuntos) {
      if (adjunto.isValid) {
        cleaned.add(adjunto);
      }
    }
    return cleaned;
  }

  Future<http.Response> _sendMultipartWithAuthRecovery({
    required String token,
    required String actionLabel,
    required Future<http.MultipartRequest> Function(String effectiveToken)
    requestBuilder,
    bool allowAuthRecovery = true,
  }) async {
    final initialToken = _resolveToken(token);
    if (initialToken.isEmpty && allowAuthRecovery) {
      // Sin token no tiene sentido enviar: el servidor respondería 401 con un
      // mensaje técnico. Se avisa de la sesión vencida para volver a ingresar.
      final unauthorizedHandler = _onUnauthorized;
      if (unauthorizedHandler != null) {
        await unauthorizedHandler();
      }
      throw ApiException(message: _sessionExpiredMessage, statusCode: 401);
    }
    final initialRequest = await requestBuilder(initialToken);
    final initialStreamedResponse = await _safeSendMultipart(
      initialRequest,
      actionLabel: actionLabel,
    );
    final initialResponse = await http.Response.fromStream(
      initialStreamedResponse,
    );
    if (!allowAuthRecovery ||
        initialResponse.statusCode != 401 ||
        initialToken.isEmpty) {
      return initialResponse;
    }
    final refreshHandler = _onUnauthorizedRefresh;
    if (refreshHandler == null) {
      final unauthorizedHandler = _onUnauthorized;
      if (unauthorizedHandler != null) {
        await unauthorizedHandler();
      }
      return initialResponse;
    }
    try {
      final nextToken = await refreshHandler(initialToken);
      if (nextToken == null || nextToken.trim().isEmpty) {
        final unauthorizedHandler = _onUnauthorized;
        if (unauthorizedHandler != null) {
          await unauthorizedHandler();
        }
        return initialResponse;
      }
      final retryRequest = await requestBuilder(nextToken.trim());
      final retryStreamedResponse = await _safeSendMultipart(
        retryRequest,
        actionLabel: actionLabel,
      );
      final retryResponse = await http.Response.fromStream(
        retryStreamedResponse,
      );
      if (retryResponse.statusCode == 401 && _onUnauthorized != null) {
        await _onUnauthorized!.call();
      }
      return retryResponse;
    } catch (e) {
      _log.debug('Error en reintento multipart auth recovery: $e');
      return initialResponse;
    }
  }

  _ApiErrorData _extractApiError(
    http.Response response, {
    required String fallback,
  }) {
    try {
      final json = _decodeObject(response.body);
      var message = fallback;
      final value = json['error'];
      if (value is String && value.trim().isNotEmpty) {
        message = value.trim();
      }
      if (response.statusCode == 401 &&
          _technicalAuthErrors.contains(message.toLowerCase())) {
        message = _sessionExpiredMessage;
      }
      final distancia = _parseDouble(json['distancia_m']);
      final tolerancia = _parseDouble(json['tolerancia_m']);
      if (distancia != null && tolerancia != null) {
        final distStr = distancia.toStringAsFixed(1);
        final tolStr = tolerancia.toStringAsFixed(1);
        message = '$message Distancia: $distStr m. Tolerancia: $tolStr m.';
      }
      final alertaFraude = _parseBool(json['alerta_fraude']);
      final eventoId = _parseInt(json['evento_id']);
      final codeValue = json['code'];
      final code = codeValue is String ? codeValue.trim() : null;
      final cooldownSegundosRestantes = _parseInt(
        json['cooldown_segundos_restantes'],
      );
      return _ApiErrorData(
        message: message,
        alertaFraude: alertaFraude,
        eventoId: eventoId,
        distanciaM: distancia,
        toleranciaM: tolerancia,
        code: (code == null || code.isEmpty) ? null : code,
        cooldownSegundosRestantes: cooldownSegundosRestantes,
      );
    } catch (_) {
      return _ApiErrorData(message: fallback);
    }
  }

  bool? _parseBool(dynamic value) {
    if (value is bool) {
      return value;
    }
    if (value is num) {
      return value != 0;
    }
    if (value is String) {
      final normalized = value.trim().toLowerCase();
      if (normalized == '1' || normalized == 'true' || normalized == 'si') {
        return true;
      }
      if (normalized == '0' || normalized == 'false' || normalized == 'no') {
        return false;
      }
    }
    return null;
  }

  int? _parseInt(dynamic value) {
    if (value is int) {
      return value;
    }
    if (value is num) {
      return value.toInt();
    }
    if (value is String) {
      return int.tryParse(value.trim());
    }
    return null;
  }

  double? _parseDouble(dynamic value) {
    if (value is double) {
      return value;
    }
    if (value is num) {
      return value.toDouble();
    }
    if (value is String) {
      return double.tryParse(value.trim());
    }
    return null;
  }

  String _formatDate(DateTime date) {
    return '${date.year}-${_twoDigits(date.month)}-${_twoDigits(date.day)}';
  }

  String _formatTime(DateTime date) {
    return '${_twoDigits(date.hour)}:${_twoDigits(date.minute)}';
  }

  String _twoDigits(int value) => value.toString().padLeft(2, '0');
}

class LoginResponse {
  LoginResponse({required this.token, required this.empleado});

  final String token;
  final EmployeeSummary empleado;

  factory LoginResponse.fromJson(Map<String, dynamic> json) {
    final token = json['token'];
    final empleado = json['empleado'];
    if (token is! String || empleado is! Map) {
      throw const FormatException('Sesión inválida.');
    }
    return LoginResponse(
      token: token,
      empleado: EmployeeSummary.fromJson(Map<String, dynamic>.from(empleado)),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{'token': token, 'empleado': empleado.toJson()};
  }
}

class EmployeeSummary {
  EmployeeSummary({
    required this.id,
    required this.dni,
    required this.nombre,
    required this.apellido,
    required this.empresaId,
    this.foto,
    this.imagenVersion,
  });

  final int id;
  final String dni;
  final String nombre;
  final String? apellido;
  final int? empresaId;
  final String? foto;
  final int? imagenVersion;

  factory EmployeeSummary.fromJson(Map<String, dynamic> json) {
    return EmployeeSummary(
      id: (json['id'] as num?)?.toInt() ?? 0,
      dni: (json['dni'] as String?) ?? '',
      nombre: (json['nombre'] as String?) ?? '',
      apellido: json['apellido'] as String?,
      empresaId: (json['empresa_id'] as num?)?.toInt(),
      foto: _jsonString(json['foto']),
      imagenVersion: _jsonImagenVersion(json),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      'dni': dni,
      'nombre': nombre,
      'apellido': apellido,
      'empresa_id': empresaId,
      'foto': foto,
      'imagen_version': imagenVersion,
    };
  }

  String get nombreCompleto {
    final parts = <String>[nombre];
    if (apellido != null && apellido!.trim().isNotEmpty) {
      parts.add(apellido!.trim());
    }
    return parts.join(' ').trim();
  }
}

class EmployeeProfile {
  EmployeeProfile({
    required this.id,
    this.empresaId,
    this.sucursalId,
    this.sectorId,
    this.puestoId,
    this.dni,
    this.legajo,
    this.nombre,
    this.apellido,
    this.email,
    this.telefono,
    this.direccion,
    this.foto,
    this.imagenVersion,
    this.estado,
  });

  final int id;
  final int? empresaId;
  final int? sucursalId;
  final int? sectorId;
  final int? puestoId;
  final String? dni;
  final String? legajo;
  final String? nombre;
  final String? apellido;
  final String? email;
  final String? telefono;
  final String? direccion;
  final String? foto;
  final int? imagenVersion;
  final String? estado;

  factory EmployeeProfile.fromJson(Map<String, dynamic> json) {
    return EmployeeProfile(
      id: _jsonInt(json['id']) ?? 0,
      empresaId: _jsonInt(json['empresa_id']),
      sucursalId: _jsonInt(json['sucursal_id']),
      sectorId: _jsonInt(json['sector_id']),
      puestoId: _jsonInt(json['puesto_id']),
      dni: _jsonString(json['dni']),
      legajo: _jsonString(json['legajo']),
      nombre: _jsonString(json['nombre']),
      apellido: _jsonString(json['apellido']),
      email: _jsonString(json['email']),
      telefono: _jsonString(json['telefono']),
      direccion: _jsonString(json['direccion']),
      foto: _jsonString(json['foto']),
      imagenVersion: _jsonImagenVersion(json),
      estado: _jsonString(json['estado']),
    );
  }

  String get nombreCompleto {
    final parts = <String>[
      if ((nombre ?? '').trim().isNotEmpty) nombre!.trim(),
      if ((apellido ?? '').trim().isNotEmpty) apellido!.trim(),
    ];
    return parts.isEmpty ? 'Sin nombre' : parts.join(' ');
  }
}

class AsistenciaItem {
  AsistenciaItem({
    required this.id,
    this.fecha,
    this.horaEntrada,
    this.horaSalida,
    this.metodoEntrada,
    this.metodoSalida,
    this.egresoAutomatico = false,
    this.estado,
    this.observaciones,
    this.gpsOkEntrada,
    this.gpsOkSalida,
    this.gpsDistanciaEntradaM,
    this.gpsDistanciaSalidaM,
    this.gpsToleranciaEntradaM,
    this.gpsToleranciaSalidaM,
  });

  final int id;
  final String? fecha;
  final String? horaEntrada;
  final String? horaSalida;
  final String? metodoEntrada;
  final String? metodoSalida;
  final bool egresoAutomatico;
  final String? estado;
  final String? observaciones;
  final bool? gpsOkEntrada;
  final bool? gpsOkSalida;
  final double? gpsDistanciaEntradaM;
  final double? gpsDistanciaSalidaM;
  final double? gpsToleranciaEntradaM;
  final double? gpsToleranciaSalidaM;

  factory AsistenciaItem.fromJson(Map<String, dynamic> json) {
    return AsistenciaItem(
      id: _jsonInt(json['id']) ?? 0,
      fecha: _jsonString(json['fecha']),
      horaEntrada: _jsonString(json['hora_entrada']),
      horaSalida: _jsonString(json['hora_salida']),
      metodoEntrada: _jsonString(json['metodo_entrada']),
      metodoSalida: _jsonString(json['metodo_salida']),
      egresoAutomatico: _jsonBool(json['egreso_automatico']) ?? false,
      estado: _jsonString(json['estado']),
      observaciones: _jsonString(json['observaciones']),
      gpsOkEntrada: _jsonBool(json['gps_ok_entrada']),
      gpsOkSalida: _jsonBool(json['gps_ok_salida']),
      gpsDistanciaEntradaM: _jsonDouble(json['gps_distancia_entrada_m']),
      gpsDistanciaSalidaM: _jsonDouble(json['gps_distancia_salida_m']),
      gpsToleranciaEntradaM: _jsonDouble(json['gps_tolerancia_entrada_m']),
      gpsToleranciaSalidaM: _jsonDouble(json['gps_tolerancia_salida_m']),
    );
  }
}

class AsistenciasPageResult {
  AsistenciasPageResult({
    required this.items,
    required this.page,
    required this.perPage,
    required this.total,
  });

  final List<AsistenciaItem> items;
  final int page;
  final int perPage;
  final int total;

  factory AsistenciasPageResult.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = <AsistenciaItem>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map<String, dynamic>) {
          items.add(AsistenciaItem.fromJson(raw));
        } else if (raw is Map) {
          items.add(AsistenciaItem.fromJson(Map<String, dynamic>.from(raw)));
        }
      }
    }
    return AsistenciasPageResult(
      items: items,
      page: _jsonInt(json['page']) ?? 1,
      perPage: _jsonInt(json['per_page']) ?? 20,
      total: _jsonInt(json['total']) ?? items.length,
    );
  }
}

class MarcaItem {
  MarcaItem({
    required this.id,
    this.corregidaManualmente = false,
    this.esAutomatica = false,
    this.esResumen = false,
    this.asistenciaId,
    this.fecha,
    this.hora,
    this.accion,
    this.metodo,
    this.tipoMarca,
    this.estado,
    this.observaciones,
    this.lat,
    this.lon,
    this.gpsOk,
    this.gpsDistanciaM,
    this.gpsToleranciaM,
    this.fechaCreacion,
  });

  final int id;
  final bool corregidaManualmente;

  /// Egreso cargado por el sistema porque el empleado olvidó fichar.
  final bool esAutomatica;
  final bool esResumen;
  final int? asistenciaId;
  final String? fecha;
  final String? hora;
  final String? accion;
  final String? metodo;
  final String? tipoMarca;
  final String? estado;
  final String? observaciones;
  final double? lat;
  final double? lon;
  final bool? gpsOk;
  final double? gpsDistanciaM;
  final double? gpsToleranciaM;
  final String? fechaCreacion;

  factory MarcaItem.fromJson(Map<String, dynamic> json) {
    return MarcaItem(
      id: _jsonInt(json['id']) ?? 0,
      corregidaManualmente: _jsonBool(json['corregida_manualmente']) ?? false,
      esAutomatica:
          _jsonBool(json['es_automatica']) ??
          (_jsonString(json['metodo']) == 'automatico'),
      esResumen: _jsonBool(json['es_resumen']) ?? false,
      asistenciaId: _jsonInt(json['asistencia_id']),
      fecha: _jsonString(json['fecha']),
      hora: _jsonString(json['hora']),
      accion: _jsonString(json['accion']),
      metodo: _jsonString(json['metodo']),
      tipoMarca: _jsonString(json['tipo_marca']),
      estado: _jsonString(json['estado']),
      observaciones: _jsonString(json['observaciones']),
      lat: _jsonDouble(json['lat']),
      lon: _jsonDouble(json['lon']),
      gpsOk: _jsonBool(json['gps_ok']),
      gpsDistanciaM: _jsonDouble(json['gps_distancia_m']),
      gpsToleranciaM: _jsonDouble(json['gps_tolerancia_m']),
      fechaCreacion: _jsonString(json['fecha_creacion']),
    );
  }
}

class MarcasPageResult {
  MarcasPageResult({
    required this.items,
    required this.page,
    required this.perPage,
    required this.total,
  });

  final List<MarcaItem> items;
  final int page;
  final int perPage;
  final int total;

  factory MarcasPageResult.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = <MarcaItem>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map<String, dynamic>) {
          items.add(MarcaItem.fromJson(raw));
        } else if (raw is Map) {
          items.add(MarcaItem.fromJson(Map<String, dynamic>.from(raw)));
        }
      }
    }
    return MarcasPageResult(
      items: items,
      page: _jsonInt(json['page']) ?? 1,
      perPage: _jsonInt(json['per_page']) ?? 20,
      total: _jsonInt(json['total']) ?? items.length,
    );
  }
}

class EmployeeStatsResponse {
  EmployeeStatsResponse({
    required this.periodo,
    required this.totales,
    required this.kpis,
    required this.jornadas,
    required this.justificaciones,
    required this.vacaciones,
    required this.ausencias,
    required this.series,
  });

  final StatsPeriodo periodo;
  final StatsTotales totales;
  final StatsKpis kpis;
  final StatsJornadas jornadas;
  final StatsJustificaciones justificaciones;
  final StatsVacaciones vacaciones;
  final StatsAusencias ausencias;
  final StatsSeries series;

  factory EmployeeStatsResponse.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic> map(dynamic value) {
      if (value is Map<String, dynamic>) {
        return value;
      }
      if (value is Map) {
        return Map<String, dynamic>.from(value);
      }
      return <String, dynamic>{};
    }

    return EmployeeStatsResponse(
      periodo: StatsPeriodo.fromJson(map(json['periodo'])),
      totales: StatsTotales.fromJson(map(json['totales'])),
      kpis: StatsKpis.fromJson(map(json['kpis'])),
      jornadas: StatsJornadas.fromJson(map(json['jornadas'])),
      justificaciones: StatsJustificaciones.fromJson(
        map(json['justificaciones']),
      ),
      vacaciones: StatsVacaciones.fromJson(map(json['vacaciones'])),
      ausencias: StatsAusencias.fromJson(map(json['ausencias'])),
      series: StatsSeries.fromJson(map(json['series'])),
    );
  }
}

class StatsPeriodo {
  StatsPeriodo({this.desde, this.hasta, required this.dias});

  final String? desde;
  final String? hasta;
  final int dias;

  factory StatsPeriodo.fromJson(Map<String, dynamic> json) {
    return StatsPeriodo(
      desde: _jsonString(json['desde']),
      hasta: _jsonString(json['hasta']),
      dias: _jsonInt(json['dias']) ?? 0,
    );
  }
}

class StatsTotales {
  StatsTotales({
    required this.registros,
    required this.ok,
    required this.tarde,
    required this.ausente,
    required this.salidaAnticipada,
    required this.sinEstado,
  });

  final int registros;
  final int ok;
  final int tarde;
  final int ausente;
  final int salidaAnticipada;
  final int sinEstado;

  factory StatsTotales.fromJson(Map<String, dynamic> json) {
    return StatsTotales(
      registros: _jsonInt(json['registros']) ?? 0,
      ok: _jsonInt(json['ok']) ?? 0,
      tarde: _jsonInt(json['tarde']) ?? 0,
      ausente: _jsonInt(json['ausente']) ?? 0,
      salidaAnticipada: _jsonInt(json['salida_anticipada']) ?? 0,
      sinEstado: _jsonInt(json['sin_estado']) ?? 0,
    );
  }
}

class StatsKpis {
  StatsKpis({
    required this.puntualidadPct,
    required this.ausentismoPct,
    required this.cumplimientoJornadaPct,
    required this.noShowPct,
    required this.tasaSalidaAnticipadaPct,
    required this.adherenciaPct,
    required this.horasTotales,
    required this.horasPromedio,
    required this.rachaDiasOk,
    required this.diasLaborables,
    required this.diasConRegistro,
    required this.gpsIncidencias,
  });

  final double puntualidadPct;
  final double ausentismoPct;
  final double cumplimientoJornadaPct;
  final double noShowPct;
  final double tasaSalidaAnticipadaPct;
  // v1.11.0 ──────────────────────────────
  final double adherenciaPct;
  final double horasTotales;
  final double horasPromedio;
  final int rachaDiasOk;
  final int diasLaborables;
  final int diasConRegistro;
  final int gpsIncidencias;

  factory StatsKpis.fromJson(Map<String, dynamic> json) {
    return StatsKpis(
      puntualidadPct: _jsonDouble(json['puntualidad_pct']) ?? 0.0,
      ausentismoPct: _jsonDouble(json['ausentismo_pct']) ?? 0.0,
      cumplimientoJornadaPct:
          _jsonDouble(json['cumplimiento_jornada_pct']) ?? 0.0,
      noShowPct: _jsonDouble(json['no_show_pct']) ?? 0.0,
      tasaSalidaAnticipadaPct:
          _jsonDouble(json['tasa_salida_anticipada_pct']) ?? 0.0,
      adherenciaPct: _jsonDouble(json['adherencia_pct']) ?? 0.0,
      horasTotales: _jsonDouble(json['horas_totales']) ?? 0.0,
      horasPromedio: _jsonDouble(json['horas_promedio']) ?? 0.0,
      rachaDiasOk: _jsonInt(json['racha_ok']) ?? 0,
      diasLaborables: _jsonInt(json['dias_laborables']) ?? 0,
      diasConRegistro: _jsonInt(json['dias_con_registro']) ?? 0,
      gpsIncidencias: _jsonInt(json['gps_incidencias']) ?? 0,
    );
  }
}

class StatsJornadas {
  StatsJornadas({
    required this.completas,
    required this.conMarca,
    required this.incompletas,
  });

  final int completas;
  final int conMarca;
  final int incompletas;

  factory StatsJornadas.fromJson(Map<String, dynamic> json) {
    return StatsJornadas(
      completas: _jsonInt(json['completas']) ?? 0,
      conMarca: _jsonInt(json['con_marca']) ?? 0,
      incompletas: _jsonInt(json['incompletas']) ?? 0,
    );
  }
}

class StatsJustificaciones {
  StatsJustificaciones({
    required this.total,
    required this.pendientes,
    required this.aprobadas,
    required this.rechazadas,
    required this.tasaAprobacionPct,
    required this.tasaJustificacionPct,
  });

  final int total;
  final int pendientes;
  final int aprobadas;
  final int rechazadas;
  final double tasaAprobacionPct;
  final double tasaJustificacionPct;

  factory StatsJustificaciones.fromJson(Map<String, dynamic> json) {
    return StatsJustificaciones(
      total: _jsonInt(json['total']) ?? 0,
      pendientes: _jsonInt(json['pendientes']) ?? 0,
      aprobadas: _jsonInt(json['aprobadas']) ?? 0,
      rechazadas: _jsonInt(json['rechazadas']) ?? 0,
      tasaAprobacionPct: _jsonDouble(json['tasa_aprobacion_pct']) ?? 0.0,
      tasaJustificacionPct: _jsonDouble(json['tasa_justificacion_pct']) ?? 0.0,
    );
  }
}

class StatsVacaciones {
  StatsVacaciones({required this.eventos, required this.dias});

  final int eventos;
  final int dias;

  factory StatsVacaciones.fromJson(Map<String, dynamic> json) {
    return StatsVacaciones(
      eventos: _jsonInt(json['eventos']) ?? 0,
      dias: _jsonInt(json['dias']) ?? 0,
    );
  }
}

class StatsAusencias {
  StatsAusencias({required this.total, required this.sinJustificacion});

  final int total;
  final int sinJustificacion;

  factory StatsAusencias.fromJson(Map<String, dynamic> json) {
    return StatsAusencias(
      total: _jsonInt(json['total']) ?? 0,
      sinJustificacion: _jsonInt(json['sin_justificacion']) ?? 0,
    );
  }
}

class StatsSeries {
  StatsSeries({required this.diaria, required this.semanal});

  final List<StatsDiariaItem> diaria;
  final List<StatsSemanItem> semanal;

  factory StatsSeries.fromJson(Map<String, dynamic> json) {
    List<T> parseList<T>(
      dynamic raw,
      T Function(Map<String, dynamic>) fromJson,
    ) {
      final items = <T>[];
      if (raw is! List) return items;
      for (final value in raw) {
        if (value is Map<String, dynamic>) {
          items.add(fromJson(value));
        } else if (value is Map) {
          items.add(fromJson(Map<String, dynamic>.from(value)));
        }
      }
      return items;
    }

    return StatsSeries(
      diaria: parseList(json['diaria'], StatsDiariaItem.fromJson),
      semanal: parseList(json['semanal'], StatsSemanItem.fromJson),
    );
  }
}

class StatsSemanItem {
  StatsSemanItem({
    this.semana,
    this.desde,
    this.hasta,
    required this.registros,
    required this.ok,
    required this.tarde,
    required this.ausente,
    required this.puntualidadPct,
    required this.ausentismoPct,
  });

  final String? semana;
  final String? desde;
  final String? hasta;
  final int registros;
  final int ok;
  final int tarde;
  final int ausente;
  final double puntualidadPct;
  final double ausentismoPct;

  factory StatsSemanItem.fromJson(Map<String, dynamic> json) {
    return StatsSemanItem(
      semana: _jsonString(json['semana']),
      desde: _jsonString(json['desde']),
      hasta: _jsonString(json['hasta']),
      registros: _jsonInt(json['registros']) ?? 0,
      ok: _jsonInt(json['ok']) ?? 0,
      tarde: _jsonInt(json['tarde']) ?? 0,
      ausente: _jsonInt(json['ausente']) ?? 0,
      puntualidadPct: _jsonDouble(json['puntualidad_pct']) ?? 0.0,
      ausentismoPct: _jsonDouble(json['ausentismo_pct']) ?? 0.0,
    );
  }
}

class StatsDiariaItem {
  StatsDiariaItem({
    this.fecha,
    required this.registros,
    required this.ok,
    required this.tarde,
    required this.ausente,
    required this.salidaAnticipada,
    required this.puntualidadPct,
    required this.ausentismoPct,
  });

  final String? fecha;
  final int registros;
  final int ok;
  final int tarde;
  final int ausente;
  final int salidaAnticipada;
  final double puntualidadPct;
  final double ausentismoPct;

  factory StatsDiariaItem.fromJson(Map<String, dynamic> json) {
    return StatsDiariaItem(
      fecha: _jsonString(json['fecha']),
      registros: _jsonInt(json['registros']) ?? 0,
      ok: _jsonInt(json['ok']) ?? 0,
      tarde: _jsonInt(json['tarde']) ?? 0,
      ausente: _jsonInt(json['ausente']) ?? 0,
      salidaAnticipada: _jsonInt(json['salida_anticipada']) ?? 0,
      puntualidadPct: _jsonDouble(json['puntualidad_pct']) ?? 0.0,
      ausentismoPct: _jsonDouble(json['ausentismo_pct']) ?? 0.0,
    );
  }
}

class ProfileUpdateResponse {
  ProfileUpdateResponse({
    required this.id,
    this.telefono,
    this.direccion,
    this.foto,
    this.imagenVersion,
  });

  final int id;
  final String? telefono;
  final String? direccion;
  final String? foto;
  final int? imagenVersion;

  factory ProfileUpdateResponse.fromJson(Map<String, dynamic> json) {
    return ProfileUpdateResponse(
      id: _jsonInt(json['id']) ?? 0,
      telefono: _jsonString(json['telefono']),
      direccion: _jsonString(json['direccion']),
      foto: _jsonString(json['foto']),
      imagenVersion: _jsonImagenVersion(json),
    );
  }
}

class FichadaResponse {
  FichadaResponse({
    required this.id,
    required this.estado,
    this.accion,
    this.marcaId,
    this.tipoMarca,
    this.gpsOk,
    this.distanciaM,
    this.toleranciaM,
    this.totalMarcasDia,
  });

  final int id;
  final String? estado;
  final String? accion;
  final int? marcaId;
  final String? tipoMarca;
  final bool? gpsOk;
  final double? distanciaM;
  final double? toleranciaM;
  final int? totalMarcasDia;

  factory FichadaResponse.fromJson(Map<String, dynamic> json) {
    int? parseInt(dynamic value) {
      if (value is int) {
        return value;
      }
      if (value is num) {
        return value.toInt();
      }
      if (value is String) {
        return int.tryParse(value.trim());
      }
      return null;
    }

    double? parseDouble(dynamic value) {
      if (value is double) {
        return value;
      }
      if (value is num) {
        return value.toDouble();
      }
      if (value is String) {
        return double.tryParse(value.trim());
      }
      return null;
    }

    bool? parseBool(dynamic value) {
      if (value is bool) {
        return value;
      }
      if (value is num) {
        return value != 0;
      }
      if (value is String) {
        final normalized = value.trim().toLowerCase();
        if (normalized == '1' || normalized == 'true' || normalized == 'si') {
          return true;
        }
        if (normalized == '0' || normalized == 'false' || normalized == 'no') {
          return false;
        }
      }
      return null;
    }

    return FichadaResponse(
      id: parseInt(json['id']) ?? 0,
      estado: json['estado'] as String?,
      accion: json['accion'] as String?,
      marcaId: parseInt(json['marca_id']),
      tipoMarca: json['tipo_marca'] as String?,
      gpsOk: parseBool(json['gps_ok']),
      distanciaM: parseDouble(json['distancia_m']),
      toleranciaM: parseDouble(json['tolerancia_m']),
      totalMarcasDia: parseInt(json['total_marcas_dia']),
    );
  }
}

class AttendanceConfig {
  AttendanceConfig({
    required this.empresaId,
    required this.requiereQr,
    required this.requiereFoto,
    required this.requiereGeo,
    required this.toleranciaGlobal,
    required this.cooldownScanSegundos,
    required this.intervaloMinimoFichadasMinutos,
    required this.metodosHabilitados,
    this.facialPolicy = const FacialPolicyConfig(),
  });

  final int? empresaId;
  final bool requiereQr;
  final bool requiereFoto;
  final bool requiereGeo;
  final int? toleranciaGlobal;
  final int cooldownScanSegundos;
  final int? intervaloMinimoFichadasMinutos;
  final List<String> metodosHabilitados;
  final FacialPolicyConfig facialPolicy;

  factory AttendanceConfig.fromJson(Map<String, dynamic> json) {
    bool parseBool(dynamic value) {
      if (value is bool) {
        return value;
      }
      if (value is num) {
        return value != 0;
      }
      if (value is String) {
        final normalized = value.trim().toLowerCase();
        return normalized == '1' || normalized == 'true' || normalized == 'si';
      }
      return false;
    }

    int? parseInt(dynamic value) {
      if (value is int) {
        return value;
      }
      if (value is num) {
        return value.toInt();
      }
      if (value is String) {
        return int.tryParse(value.trim());
      }
      return null;
    }

    List<String> parseStringList(dynamic value) {
      if (value is! List) {
        return const <String>[];
      }
      final items = <String>[];
      for (final item in value) {
        if (item is String) {
          final normalized = item.trim().toLowerCase();
          if (normalized.isNotEmpty) {
            items.add(normalized);
          }
        }
      }
      return items;
    }

    final parsedMethods = parseStringList(json['metodos_habilitados']);

    return AttendanceConfig(
      empresaId: parseInt(json['empresa_id']),
      requiereQr: parseBool(json['requiere_qr']),
      requiereFoto: parseBool(json['requiere_foto']),
      requiereGeo: parseBool(json['requiere_geo']),
      toleranciaGlobal: parseInt(json['tolerancia_global']),
      cooldownScanSegundos: parseInt(json['cooldown_scan_segundos']) ?? 0,
      intervaloMinimoFichadasMinutos: parseInt(
        json['intervalo_minimo_fichadas_minutos'],
      ),
      metodosHabilitados: parsedMethods,
      facialPolicy: FacialPolicyConfig.fromJson(json['facial_policy']),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'empresa_id': empresaId,
      'requiere_qr': requiereQr,
      'requiere_foto': requiereFoto,
      'requiere_geo': requiereGeo,
      'tolerancia_global': toleranciaGlobal,
      'cooldown_scan_segundos': cooldownScanSegundos,
      'intervalo_minimo_fichadas_minutos': intervaloMinimoFichadasMinutos,
      'metodos_habilitados': metodosHabilitados,
      'facial_policy': facialPolicy.toJson(),
    };
  }

  bool isMetodoHabilitado(String metodo) {
    final normalized = metodo.trim().toLowerCase();
    if (normalized.isEmpty) {
      return false;
    }
    if (metodosHabilitados.isEmpty) {
      return true;
    }
    return metodosHabilitados.contains(normalized);
  }
}

class ApiException implements Exception {
  ApiException({
    required this.message,
    this.statusCode,
    this.alertaFraude,
    this.eventoId,
    this.distanciaM,
    this.toleranciaM,
    this.code,
    this.cooldownSegundosRestantes,
  });

  final String message;
  final int? statusCode;
  final bool? alertaFraude;
  final int? eventoId;
  final double? distanciaM;
  final double? toleranciaM;
  final String? code;
  final int? cooldownSegundosRestantes;

  @override
  String toString() {
    if (statusCode == null) {
      return message;
    }
    return '$statusCode: $message';
  }
}

class SecurityEventsPageResult {
  SecurityEventsPageResult({
    required this.items,
    required this.page,
    required this.perPage,
    required this.total,
  });

  final List<SecurityEventItem> items;
  final int page;
  final int perPage;
  final int total;

  factory SecurityEventsPageResult.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = <SecurityEventItem>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map<String, dynamic>) {
          items.add(SecurityEventItem.fromJson(raw));
          continue;
        }
        if (raw is Map) {
          items.add(SecurityEventItem.fromJson(Map<String, dynamic>.from(raw)));
        }
      }
    }
    return SecurityEventsPageResult(
      items: items,
      page: (json['page'] as num?)?.toInt() ?? 1,
      perPage: (json['per_page'] as num?)?.toInt() ?? 20,
      total: (json['total'] as num?)?.toInt() ?? items.length,
    );
  }
}

class SecurityEventItem {
  SecurityEventItem({
    required this.id,
    required this.tipoEvento,
    required this.severidad,
    required this.alertaFraude,
    required this.fecha,
    this.fechaOperacion,
    this.horaOperacion,
    this.lat,
    this.lon,
    this.refLat,
    this.refLon,
    this.distanciaM,
    this.toleranciaM,
    this.sucursalId,
  });

  final int id;
  final String? tipoEvento;
  final String? severidad;
  final bool alertaFraude;
  final String? fecha;
  final String? fechaOperacion;
  final String? horaOperacion;
  final double? lat;
  final double? lon;
  final double? refLat;
  final double? refLon;
  final double? distanciaM;
  final double? toleranciaM;
  final int? sucursalId;

  factory SecurityEventItem.fromJson(Map<String, dynamic> json) {
    int? parseInt(dynamic value) {
      if (value is int) {
        return value;
      }
      if (value is num) {
        return value.toInt();
      }
      if (value is String) {
        return int.tryParse(value.trim());
      }
      return null;
    }

    double? parseDouble(dynamic value) {
      if (value is double) {
        return value;
      }
      if (value is num) {
        return value.toDouble();
      }
      if (value is String) {
        return double.tryParse(value.trim());
      }
      return null;
    }

    bool parseBool(dynamic value) {
      if (value is bool) {
        return value;
      }
      if (value is num) {
        return value != 0;
      }
      if (value is String) {
        final normalized = value.trim().toLowerCase();
        return normalized == '1' || normalized == 'true' || normalized == 'si';
      }
      return false;
    }

    return SecurityEventItem(
      id: parseInt(json['id']) ?? 0,
      tipoEvento: json['tipo_evento'] as String?,
      severidad: json['severidad'] as String?,
      alertaFraude: parseBool(json['alerta_fraude']),
      fecha: json['fecha'] as String?,
      fechaOperacion: json['fecha_operacion'] as String?,
      horaOperacion: json['hora_operacion'] as String?,
      lat: parseDouble(json['lat']),
      lon: parseDouble(json['lon']),
      refLat: parseDouble(json['ref_lat']),
      refLon: parseDouble(json['ref_lon']),
      distanciaM: parseDouble(json['distancia_m']),
      toleranciaM: parseDouble(json['tolerancia_m']),
      sucursalId: parseInt(json['sucursal_id']),
    );
  }
}

// ─── Adelantos ───────────────────────────────────────────────────────────────

class AdelantosPageResult {
  AdelantosPageResult({
    required this.items,
    required this.page,
    required this.perPage,
    required this.total,
  });

  final List<AdelantoItem> items;
  final int page;
  final int perPage;
  final int total;

  factory AdelantosPageResult.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = <AdelantoItem>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map<String, dynamic>) {
          items.add(AdelantoItem.fromJson(raw));
        } else if (raw is Map) {
          items.add(AdelantoItem.fromJson(Map<String, dynamic>.from(raw)));
        }
      }
    }
    return AdelantosPageResult(
      items: items,
      page: _jsonInt(json['page']) ?? 1,
      perPage: _jsonInt(json['per_page']) ?? 20,
      total: _jsonInt(json['total']) ?? items.length,
    );
  }
}

class AdelantoItem {
  AdelantoItem({
    required this.id,
    required this.periodo,
    required this.periodoYear,
    required this.periodoMonth,
    this.fechaSolicitud,
    this.estado,
    this.createdAt,
    this.resueltoAt,
    this.resueltoPor,
  });

  final int id;
  final String periodo;
  final int periodoYear;
  final int periodoMonth;
  final String? fechaSolicitud;
  final String? estado;
  final String? createdAt;
  final String? resueltoAt;
  final String? resueltoPor;

  factory AdelantoItem.fromJson(Map<String, dynamic> json) {
    return AdelantoItem(
      id: _jsonInt(json['id']) ?? 0,
      periodo: _jsonString(json['periodo']) ?? '',
      periodoYear: _jsonInt(json['periodo_year']) ?? 0,
      periodoMonth: _jsonInt(json['periodo_month']) ?? 0,
      fechaSolicitud: _jsonString(json['fecha_solicitud']),
      estado: _jsonString(json['estado']),
      createdAt: _jsonString(json['created_at']),
      resueltoAt: _jsonString(json['resuelto_at']),
      resueltoPor: _jsonString(json['resuelto_by_usuario']),
    );
  }
}

class AdelantoResumenResponse {
  AdelantoResumenResponse({
    required this.periodo,
    required this.periodoYear,
    required this.periodoMonth,
    required this.yaSolicitado,
    required this.totalHistorial,
    required this.pendientesTotal,
    this.adelantoMesActual,
    this.ultimoAdelanto,
  });

  final String periodo;
  final int periodoYear;
  final int periodoMonth;
  final bool yaSolicitado;
  final int totalHistorial;
  final int pendientesTotal;
  final AdelantoItem? adelantoMesActual;
  final AdelantoItem? ultimoAdelanto;

  factory AdelantoResumenResponse.fromJson(Map<String, dynamic> json) {
    AdelantoItem? parseAdelanto(dynamic raw) {
      if (raw is Map<String, dynamic>) return AdelantoItem.fromJson(raw);
      if (raw is Map) {
        return AdelantoItem.fromJson(Map<String, dynamic>.from(raw));
      }
      return null;
    }

    return AdelantoResumenResponse(
      periodo: _jsonString(json['periodo']) ?? '',
      periodoYear: _jsonInt(json['periodo_year']) ?? 0,
      periodoMonth: _jsonInt(json['periodo_month']) ?? 0,
      yaSolicitado: json['ya_solicitado'] == true,
      totalHistorial: _jsonInt(json['total_historial']) ?? 0,
      pendientesTotal: _jsonInt(json['pendientes_total']) ?? 0,
      adelantoMesActual: parseAdelanto(json['adelanto_mes_actual']),
      ultimoAdelanto: parseAdelanto(json['ultimo_adelanto']),
    );
  }
}

class AdelantoEstadoResponse {
  AdelantoEstadoResponse({
    required this.periodo,
    required this.periodoYear,
    required this.periodoMonth,
    required this.yaSolicitado,
    this.adelanto,
  });

  final String periodo;
  final int periodoYear;
  final int periodoMonth;
  final bool yaSolicitado;
  final AdelantoItem? adelanto;

  factory AdelantoEstadoResponse.fromJson(Map<String, dynamic> json) {
    final raw = json['adelanto'];
    return AdelantoEstadoResponse(
      periodo: _jsonString(json['periodo']) ?? '',
      periodoYear: _jsonInt(json['periodo_year']) ?? 0,
      periodoMonth: _jsonInt(json['periodo_month']) ?? 0,
      yaSolicitado: json['ya_solicitado'] == true,
      adelanto: raw is Map<String, dynamic>
          ? AdelantoItem.fromJson(raw)
          : raw is Map
          ? AdelantoItem.fromJson(Map<String, dynamic>.from(raw))
          : null,
    );
  }
}

// ─── Pedidos de Mercadería ───────────────────────────────────────────────────

class PedidoMercaderiaLinea {
  const PedidoMercaderiaLinea({
    required this.articuloId,
    this.cantidadBultos = 0,
    this.cantidadUnidades = 0,
  });

  final int articuloId;
  final int cantidadBultos;
  final int cantidadUnidades;
}

class PedidoMercaderiaItemLinea {
  PedidoMercaderiaItemLinea({
    required this.id,
    required this.articuloId,
    this.codigoArticulo,
    this.descripcion,
    this.unidadesPorBulto,
    required this.cantidadBultos,
    required this.cantidadUnidades,
    required this.totalUnidades,
  });

  final int id;
  final int articuloId;
  final String? codigoArticulo;
  final String? descripcion;
  final int? unidadesPorBulto;
  final int cantidadBultos;
  final int cantidadUnidades;
  final int totalUnidades;

  factory PedidoMercaderiaItemLinea.fromJson(Map<String, dynamic> json) {
    return PedidoMercaderiaItemLinea(
      id: _jsonInt(json['id']) ?? 0,
      articuloId: _jsonInt(json['articulo_id']) ?? 0,
      codigoArticulo: _jsonString(json['codigo_articulo']),
      descripcion: _jsonString(json['descripcion']),
      unidadesPorBulto: _jsonInt(json['unidades_por_bulto']),
      cantidadBultos: _jsonInt(json['cantidad_bultos']) ?? 0,
      cantidadUnidades: _jsonInt(json['cantidad_unidades']) ?? 0,
      totalUnidades: _jsonInt(json['total_unidades']) ?? 0,
    );
  }
}

class PedidoMercaderiaItem {
  PedidoMercaderiaItem({
    required this.id,
    this.periodo,
    this.periodoYear,
    this.periodoMonth,
    this.fechaPedido,
    this.estado,
    this.cantidadItems,
    this.totalBultos,
    this.totalUnidades,
    this.motivoRechazo,
    this.createdAt,
    this.resueltaAt,
    this.resueltoByUsuario,
    required this.items,
  });

  final int id;
  final String? periodo;
  final int? periodoYear;
  final int? periodoMonth;
  final String? fechaPedido;
  final String? estado;
  final int? cantidadItems;
  final int? totalBultos;
  final int? totalUnidades;
  final String? motivoRechazo;
  final String? createdAt;
  final String? resueltaAt;
  final String? resueltoByUsuario;
  final List<PedidoMercaderiaItemLinea> items;

  factory PedidoMercaderiaItem.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = <PedidoMercaderiaItemLinea>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map<String, dynamic>) {
          items.add(PedidoMercaderiaItemLinea.fromJson(raw));
        } else if (raw is Map) {
          items.add(
            PedidoMercaderiaItemLinea.fromJson(Map<String, dynamic>.from(raw)),
          );
        }
      }
    }
    return PedidoMercaderiaItem(
      id: _jsonInt(json['id']) ?? 0,
      periodo: _jsonString(json['periodo']),
      periodoYear: _jsonInt(json['periodo_year']),
      periodoMonth: _jsonInt(json['periodo_month']),
      fechaPedido: _jsonString(json['fecha_pedido']),
      estado: _jsonString(json['estado']),
      cantidadItems: _jsonInt(json['cantidad_items']),
      totalBultos: _jsonInt(json['total_bultos']),
      totalUnidades: _jsonInt(json['total_unidades']),
      motivoRechazo: _jsonString(json['motivo_rechazo']),
      createdAt: _jsonString(json['created_at']),
      resueltaAt: _jsonString(json['resuelto_at']),
      resueltoByUsuario: _jsonString(json['resuelto_by_usuario']),
      items: items,
    );
  }
}

class PedidosMercaderiaPageResult {
  PedidosMercaderiaPageResult({
    required this.items,
    required this.page,
    required this.perPage,
    required this.total,
  });

  final List<PedidoMercaderiaItem> items;
  final int page;
  final int perPage;
  final int total;

  factory PedidosMercaderiaPageResult.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = <PedidoMercaderiaItem>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map<String, dynamic>) {
          items.add(PedidoMercaderiaItem.fromJson(raw));
        } else if (raw is Map) {
          items.add(
            PedidoMercaderiaItem.fromJson(Map<String, dynamic>.from(raw)),
          );
        }
      }
    }
    return PedidosMercaderiaPageResult(
      items: items,
      page: _jsonInt(json['page']) ?? 1,
      perPage: _jsonInt(json['per_page']) ?? 20,
      total: _jsonInt(json['total']) ?? items.length,
    );
  }
}

class PedidoMercaderiaEstadoResponse {
  PedidoMercaderiaEstadoResponse({
    required this.periodo,
    required this.periodoYear,
    required this.periodoMonth,
    required this.yaSolicitado,
    this.pedido,
  });

  final String periodo;
  final int periodoYear;
  final int periodoMonth;
  final bool yaSolicitado;
  final PedidoMercaderiaItem? pedido;

  factory PedidoMercaderiaEstadoResponse.fromJson(Map<String, dynamic> json) {
    final raw = json['pedido'];
    return PedidoMercaderiaEstadoResponse(
      periodo: _jsonString(json['periodo']) ?? '',
      periodoYear: _jsonInt(json['periodo_year']) ?? 0,
      periodoMonth: _jsonInt(json['periodo_month']) ?? 0,
      yaSolicitado: json['ya_solicitado'] == true,
      pedido: raw is Map<String, dynamic>
          ? PedidoMercaderiaItem.fromJson(raw)
          : raw is Map
          ? PedidoMercaderiaItem.fromJson(Map<String, dynamic>.from(raw))
          : null,
    );
  }
}

class PedidoMercaderiaResumenResponse {
  PedidoMercaderiaResumenResponse({
    required this.periodo,
    required this.periodoYear,
    required this.periodoMonth,
    required this.yaSolicitado,
    required this.totalHistorial,
    required this.historialAprobadosTotal,
    required this.pendientesTotal,
    this.pedidoMesActual,
    this.ultimoPedido,
    this.ultimoPedidoAprobado,
  });

  final String periodo;
  final int periodoYear;
  final int periodoMonth;
  final bool yaSolicitado;
  final int totalHistorial;
  final int historialAprobadosTotal;
  final int pendientesTotal;
  final PedidoMercaderiaItem? pedidoMesActual;
  final PedidoMercaderiaItem? ultimoPedido;
  final PedidoMercaderiaItem? ultimoPedidoAprobado;

  factory PedidoMercaderiaResumenResponse.fromJson(Map<String, dynamic> json) {
    PedidoMercaderiaItem? parseItem(dynamic raw) {
      if (raw is Map<String, dynamic>) {
        return PedidoMercaderiaItem.fromJson(raw);
      }
      if (raw is Map) {
        return PedidoMercaderiaItem.fromJson(Map<String, dynamic>.from(raw));
      }
      return null;
    }

    return PedidoMercaderiaResumenResponse(
      periodo: _jsonString(json['periodo']) ?? '',
      periodoYear: _jsonInt(json['periodo_year']) ?? 0,
      periodoMonth: _jsonInt(json['periodo_month']) ?? 0,
      yaSolicitado: json['ya_solicitado'] == true,
      totalHistorial: _jsonInt(json['total_historial']) ?? 0,
      historialAprobadosTotal: _jsonInt(json['historial_aprobados_total']) ?? 0,
      pendientesTotal: _jsonInt(json['pendientes_total']) ?? 0,
      pedidoMesActual: parseItem(json['pedido_mes_actual']),
      ultimoPedido: parseItem(json['ultimo_pedido']),
      ultimoPedidoAprobado: parseItem(json['ultimo_pedido_aprobado']),
    );
  }
}

class CatalogoPedidoMercaderiaItem {
  CatalogoPedidoMercaderiaItem({
    required this.id,
    this.codigoArticulo,
    this.descripcion,
    this.unidadesPorBulto,
    this.bultosPorPallet,
    this.marca,
    this.familia,
    this.sabor,
    this.division,
  });

  final int id;
  final String? codigoArticulo;
  final String? descripcion;
  final int? unidadesPorBulto;
  final int? bultosPorPallet;
  final String? marca;
  final String? familia;
  final String? sabor;
  final String? division;

  factory CatalogoPedidoMercaderiaItem.fromJson(Map<String, dynamic> json) {
    return CatalogoPedidoMercaderiaItem(
      id: _jsonInt(json['id']) ?? 0,
      codigoArticulo: _jsonString(json['codigo_articulo']),
      descripcion: _jsonString(json['descripcion']),
      unidadesPorBulto: _jsonInt(json['unidades_por_bulto']),
      bultosPorPallet: _jsonInt(json['bultos_por_pallet']),
      marca: _jsonString(json['marca']),
      familia: _jsonString(json['familia']),
      sabor: _jsonString(json['sabor']),
      division: _jsonString(json['division']),
    );
  }
}

class CatalogoPedidoMercaderiaPageResult {
  CatalogoPedidoMercaderiaPageResult({
    required this.items,
    required this.page,
    required this.perPage,
    required this.total,
  });

  final List<CatalogoPedidoMercaderiaItem> items;
  final int page;
  final int perPage;
  final int total;

  factory CatalogoPedidoMercaderiaPageResult.fromJson(
    Map<String, dynamic> json,
  ) {
    final rawItems = json['items'];
    final items = <CatalogoPedidoMercaderiaItem>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map<String, dynamic>) {
          items.add(CatalogoPedidoMercaderiaItem.fromJson(raw));
        } else if (raw is Map) {
          items.add(
            CatalogoPedidoMercaderiaItem.fromJson(
              Map<String, dynamic>.from(raw),
            ),
          );
        }
      }
    }
    return CatalogoPedidoMercaderiaPageResult(
      items: items,
      page: _jsonInt(json['page']) ?? 1,
      perPage: _jsonInt(json['per_page']) ?? 20,
      total: _jsonInt(json['total']) ?? items.length,
    );
  }
}

// ─── Justificaciones ─────────────────────────────────────────────────────────

class JustificacionAdjuntoUpload {
  const JustificacionAdjuntoUpload({
    required this.filename,
    this.path,
    this.bytes,
    this.sizeBytes,
  });

  final String filename;
  final String? path;
  final Uint8List? bytes;
  final int? sizeBytes;

  bool get hasPath => path != null && path!.trim().isNotEmpty;
  bool get hasBytes => bytes != null && bytes!.isNotEmpty;
  bool get isValid => hasPath || hasBytes;
}

class JustificacionAdjuntoItem {
  JustificacionAdjuntoItem({
    required this.id,
    this.eventoId,
    this.nombreOriginal,
    this.mimeType,
    this.extension,
    this.tamanoBytes,
    this.estado,
    this.createdAt,
    this.downloadUrl,
  });

  final int id;
  final int? eventoId;
  final String? nombreOriginal;
  final String? mimeType;
  final String? extension;
  final int? tamanoBytes;
  final String? estado;
  final String? createdAt;
  final String? downloadUrl;

  String get displayName {
    final name = nombreOriginal?.trim();
    if (name != null && name.isNotEmpty) {
      return name;
    }
    final url = downloadUrl?.trim();
    if (url != null && url.isNotEmpty) {
      final uri = Uri.tryParse(url);
      if (uri != null && uri.pathSegments.isNotEmpty) {
        final segment = uri.pathSegments.last.trim();
        if (segment.isNotEmpty) {
          return segment;
        }
      }
    }
    return 'Adjunto';
  }

  factory JustificacionAdjuntoItem.fromJson(Map<String, dynamic> json) {
    return JustificacionAdjuntoItem(
      id: _jsonInt(json['id']) ?? 0,
      eventoId: _jsonInt(json['evento_id']),
      nombreOriginal: _jsonString(json['nombre_original']),
      mimeType: _jsonString(json['mime_type']),
      extension: _jsonString(json['extension']),
      tamanoBytes: _jsonInt(json['tamano_bytes']),
      estado: _jsonString(json['estado']),
      createdAt: _jsonString(json['created_at']),
      downloadUrl: _jsonString(json['download_url']),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      if (eventoId != null) 'evento_id': eventoId,
      if (nombreOriginal != null) 'nombre_original': nombreOriginal,
      if (mimeType != null) 'mime_type': mimeType,
      if (extension != null) 'extension': extension,
      if (tamanoBytes != null) 'tamano_bytes': tamanoBytes,
      if (estado != null) 'estado': estado,
      if (createdAt != null) 'created_at': createdAt,
      if (downloadUrl != null) 'download_url': downloadUrl,
    };
  }
}

class JustificacionItem {
  JustificacionItem({
    required this.id,
    this.fecha,
    this.fechaDesde,
    this.fechaHasta,
    this.asistenciaId,
    this.asistenciaFecha,
    this.legajoEventoId,
    this.motivo,
    this.archivo,
    this.adjuntosCount,
    this.adjuntos = const <JustificacionAdjuntoItem>[],
    this.estado,
    this.createdAt,
  });

  final int id;
  final String? fecha;
  final String? fechaDesde;
  final String? fechaHasta;
  final int? asistenciaId;
  final String? asistenciaFecha;
  final int? legajoEventoId;
  final String? motivo;
  final String? archivo;
  final int? adjuntosCount;
  final List<JustificacionAdjuntoItem> adjuntos;
  final String? estado;
  final String? createdAt;

  factory JustificacionItem.fromJson(Map<String, dynamic> json) {
    final rawAdjuntos = json['adjuntos'];
    final adjuntos = <JustificacionAdjuntoItem>[];
    if (rawAdjuntos is List) {
      for (final raw in rawAdjuntos) {
        if (raw is Map<String, dynamic>) {
          adjuntos.add(JustificacionAdjuntoItem.fromJson(raw));
        } else if (raw is Map) {
          adjuntos.add(
            JustificacionAdjuntoItem.fromJson(Map<String, dynamic>.from(raw)),
          );
        }
      }
    }
    return JustificacionItem(
      id: _jsonInt(json['id']) ?? 0,
      fecha: _jsonString(json['fecha']),
      fechaDesde: _jsonString(json['fecha_desde']),
      fechaHasta: _jsonString(json['fecha_hasta']),
      asistenciaId: _jsonInt(json['asistencia_id']),
      asistenciaFecha: _jsonString(json['asistencia_fecha']),
      legajoEventoId: _jsonInt(json['legajo_evento_id']),
      motivo: _jsonString(json['motivo']),
      archivo: _jsonString(json['archivo']),
      adjuntosCount: _jsonInt(json['adjuntos_count']) ?? adjuntos.length,
      adjuntos: adjuntos,
      estado: _jsonString(json['estado']),
      createdAt: _jsonString(json['created_at']),
    );
  }

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'id': id,
      if (fecha != null) 'fecha': fecha,
      if (fechaDesde != null) 'fecha_desde': fechaDesde,
      if (fechaHasta != null) 'fecha_hasta': fechaHasta,
      if (asistenciaId != null) 'asistencia_id': asistenciaId,
      if (asistenciaFecha != null) 'asistencia_fecha': asistenciaFecha,
      if (legajoEventoId != null) 'legajo_evento_id': legajoEventoId,
      if (motivo != null) 'motivo': motivo,
      if (archivo != null) 'archivo': archivo,
      if (adjuntosCount != null) 'adjuntos_count': adjuntosCount,
      'adjuntos': adjuntos.map((item) => item.toJson()).toList(),
      if (estado != null) 'estado': estado,
      if (createdAt != null) 'created_at': createdAt,
    };
  }

  bool get hasAdjuntos =>
      (adjuntosCount ?? 0) > 0 ||
      adjuntos.isNotEmpty ||
      (archivo ?? '').trim().isNotEmpty;

  bool get hasLegacyArchivo => (archivo ?? '').trim().isNotEmpty;

  bool get hasFechaRange =>
      (fechaDesde ?? '').trim().isNotEmpty &&
      (fechaHasta ?? '').trim().isNotEmpty &&
      (fechaDesde ?? '').trim() != (fechaHasta ?? '').trim();

  String? get operativeFecha => fechaDesde ?? fecha ?? asistenciaFecha;

  String? get operativeFechaHasta => fechaHasta ?? fecha ?? asistenciaFecha;

  int get effectiveAdjuntosCount {
    final count = adjuntosCount ?? adjuntos.length;
    if (count > 0) {
      return count;
    }
    return hasLegacyArchivo ? 1 : 0;
  }
}

class JustificacionesPageResult {
  JustificacionesPageResult({
    required this.items,
    required this.page,
    required this.perPage,
    required this.total,
  });

  final List<JustificacionItem> items;
  final int page;
  final int perPage;
  final int total;

  factory JustificacionesPageResult.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = <JustificacionItem>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map<String, dynamic>) {
          items.add(JustificacionItem.fromJson(raw));
        } else if (raw is Map) {
          items.add(JustificacionItem.fromJson(Map<String, dynamic>.from(raw)));
        }
      }
    }
    return JustificacionesPageResult(
      items: items,
      page: _jsonInt(json['page']) ?? 1,
      perPage: _jsonInt(json['per_page']) ?? 20,
      total: _jsonInt(json['total']) ?? items.length,
    );
  }
}

// ─── Dashboard (GET /me/dashboard) ───────────────────────────────────────────

class DashboardResponse {
  DashboardResponse({
    required this.periodo,
    required this.asistencia,
    required this.legajo,
    required this.vacacionesActivas,
    required this.francosProximos,
    this.horarioActual,
    this.fichaje,
  });

  final DashboardPeriodo periodo;
  final EmployeeStatsResponse asistencia;
  final LegajoStats legajo;
  final List<VacacionItem> vacacionesActivas;
  final List<FrancoItem> francosProximos;
  final AsignacionHorarioConDias? horarioActual;
  final FichajeEfectividad? fichaje;

  factory DashboardResponse.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic> sub(String key) {
      final v = json[key];
      if (v is Map<String, dynamic>) return v;
      if (v is Map) return Map<String, dynamic>.from(v);
      return {};
    }

    List<T> parseList<T>(
      String key,
      T Function(Map<String, dynamic>) fromJson,
    ) {
      final raw = json[key];
      if (raw is! List) return [];
      final result = <T>[];
      for (final item in raw) {
        if (item is Map<String, dynamic>) {
          result.add(fromJson(item));
        } else if (item is Map) {
          result.add(fromJson(Map<String, dynamic>.from(item)));
        }
      }
      return result;
    }

    final rawHorario = json['horario_actual'];
    AsignacionHorarioConDias? horarioActual;
    if (rawHorario is Map<String, dynamic>) {
      horarioActual = AsignacionHorarioConDias.fromJson(rawHorario);
    } else if (rawHorario is Map) {
      horarioActual = AsignacionHorarioConDias.fromJson(
        Map<String, dynamic>.from(rawHorario),
      );
    }

    return DashboardResponse(
      periodo: DashboardPeriodo.fromJson(sub('periodo')),
      asistencia: EmployeeStatsResponse.fromJson(sub('asistencia')),
      legajo: LegajoStats.fromJson(sub('legajo')),
      vacacionesActivas: parseList('vacaciones_activas', VacacionItem.fromJson),
      francosProximos: parseList('francos_proximos', FrancoItem.fromJson),
      horarioActual: horarioActual,
      fichaje: json['fichaje'] is Map
          ? FichajeEfectividad.fromJson(
              Map<String, dynamic>.from(json['fichaje'] as Map),
            )
          : null,
    );
  }
}

/// Efectividad de fichaje del período: jornadas en las que el empleado fichó
/// su egreso. Las que cerró el sistema por olvido cuentan como error.
class FichajeEfectividad {
  FichajeEfectividad({
    required this.jornadas,
    required this.olvidos,
    this.efectividadPct,
  });

  final int jornadas;
  final int olvidos;
  final double? efectividadPct;

  factory FichajeEfectividad.fromJson(Map<String, dynamic> json) {
    final pct = json['efectividad_pct'];
    return FichajeEfectividad(
      jornadas: _jsonInt(json['jornadas']) ?? 0,
      olvidos: _jsonInt(json['olvidos']) ?? 0,
      efectividadPct: pct is num
          ? pct.toDouble()
          : double.tryParse('${pct ?? ''}'),
    );
  }
}

class DashboardPeriodo {
  DashboardPeriodo({this.desde, this.hasta, this.preset, this.diasHabiles});

  final String? desde;
  final String? hasta;
  final String? preset;
  final int? diasHabiles;

  factory DashboardPeriodo.fromJson(Map<String, dynamic> json) {
    return DashboardPeriodo(
      desde: _jsonString(json['desde']),
      hasta: _jsonString(json['hasta']),
      preset: _jsonString(json['preset']),
      diasHabiles: _jsonInt(json['dias_habiles']),
    );
  }
}

class LegajoStats {
  LegajoStats({
    required this.historico,
    required this.periodo,
    required this.porTipo,
    required this.porSeveridad,
    required this.recientes,
  });

  final LegajoHistorico historico;
  final LegajoPeriodoStats periodo;
  final List<LegajoPorTipoItem> porTipo;
  final List<LegajoPorSeveridadItem> porSeveridad;
  final List<LegajoEventoItem> recientes;

  factory LegajoStats.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic> sub(String key) {
      final v = json[key];
      if (v is Map<String, dynamic>) return v;
      if (v is Map) return Map<String, dynamic>.from(v);
      return {};
    }

    List<T> parseList<T>(
      String key,
      T Function(Map<String, dynamic>) fromJson,
    ) {
      final raw = json[key];
      if (raw is! List) return [];
      final result = <T>[];
      for (final item in raw) {
        if (item is Map<String, dynamic>) {
          result.add(fromJson(item));
        } else if (item is Map) {
          result.add(fromJson(Map<String, dynamic>.from(item)));
        }
      }
      return result;
    }

    return LegajoStats(
      historico: LegajoHistorico.fromJson(sub('historico')),
      periodo: LegajoPeriodoStats.fromJson(sub('periodo')),
      porTipo: parseList('por_tipo', LegajoPorTipoItem.fromJson),
      porSeveridad: parseList('por_severidad', LegajoPorSeveridadItem.fromJson),
      recientes: parseList('recientes', LegajoEventoItem.fromJson),
    );
  }
}

class LegajoHistorico {
  LegajoHistorico({
    required this.total,
    required this.vigentes,
    required this.anulados,
  });

  final int total;
  final int vigentes;
  final int anulados;

  factory LegajoHistorico.fromJson(Map<String, dynamic> json) {
    return LegajoHistorico(
      total: _jsonInt(json['total']) ?? 0,
      vigentes: _jsonInt(json['vigentes']) ?? 0,
      anulados: _jsonInt(json['anulados']) ?? 0,
    );
  }
}

class LegajoPeriodoStats {
  LegajoPeriodoStats({
    required this.total,
    required this.graves,
    required this.media,
    required this.leve,
    this.sinSeveridad = 0,
  });

  final int total;
  final int graves;
  final int media;
  final int leve;
  final int sinSeveridad;

  factory LegajoPeriodoStats.fromJson(Map<String, dynamic> json) {
    return LegajoPeriodoStats(
      total: _jsonInt(json['total']) ?? 0,
      graves: _jsonInt(json['graves']) ?? 0,
      media: _jsonInt(json['media']) ?? 0,
      leve: _jsonInt(json['leve']) ?? 0,
      sinSeveridad: _jsonInt(json['sin_severidad']) ?? 0,
    );
  }
}

class LegajoPorTipoItem {
  LegajoPorTipoItem({
    required this.label,
    required this.total,
    required this.pct,
  });

  final String label;
  final int total;
  final double pct;

  factory LegajoPorTipoItem.fromJson(Map<String, dynamic> json) {
    return LegajoPorTipoItem(
      label: _jsonString(json['label']) ?? '',
      total: _jsonInt(json['total']) ?? 0,
      pct: _jsonDouble(json['pct']) ?? 0.0,
    );
  }
}

class LegajoPorSeveridadItem {
  LegajoPorSeveridadItem({
    required this.severidad,
    required this.total,
    required this.pct,
  });

  final String? severidad;
  final int total;
  final double pct;

  factory LegajoPorSeveridadItem.fromJson(Map<String, dynamic> json) {
    return LegajoPorSeveridadItem(
      severidad: _jsonString(json['severidad']),
      total: _jsonInt(json['total']) ?? 0,
      pct: _jsonDouble(json['pct']) ?? 0.0,
    );
  }
}

class AsignacionHorarioConDias {
  AsignacionHorarioConDias({
    required this.id,
    this.horarioId,
    this.horarioNombre,
    this.fechaDesde,
    this.fechaHasta,
    this.dias = const [],
  });

  final int id;
  final int? horarioId;
  final String? horarioNombre;
  final String? fechaDesde;
  final String? fechaHasta;
  final List<int> dias;

  factory AsignacionHorarioConDias.fromJson(Map<String, dynamic> json) {
    final rawDias = json['dias'];
    final dias = <int>[];
    if (rawDias is List) {
      for (final d in rawDias) {
        if (d is Map) {
          final n = _jsonInt(d['dia_semana']);
          if (n != null) dias.add(n);
        }
      }
    }
    return AsignacionHorarioConDias(
      id: _jsonInt(json['id']) ?? 0,
      horarioId: _jsonInt(json['horario_id']),
      horarioNombre: _jsonString(json['horario_nombre']),
      fechaDesde: _jsonString(json['fecha_desde']),
      fechaHasta: _jsonString(json['fecha_hasta']),
      dias: dias,
    );
  }
}

int? _jsonInt(dynamic value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value.trim());
  }
  return null;
}

double? _jsonDouble(dynamic value) {
  if (value is double) {
    return value;
  }
  if (value is num) {
    return value.toDouble();
  }
  if (value is String) {
    return double.tryParse(value.trim());
  }
  return null;
}

bool? _jsonBool(dynamic value) {
  if (value is bool) {
    return value;
  }
  if (value is num) {
    return value != 0;
  }
  if (value is String) {
    final normalized = value.trim().toLowerCase();
    if (normalized == '1' || normalized == 'true' || normalized == 'si') {
      return true;
    }
    if (normalized == '0' || normalized == 'false' || normalized == 'no') {
      return false;
    }
  }
  return null;
}

String? _jsonString(dynamic value) {
  if (value is String) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
  return null;
}

int? _jsonImagenVersion(Map<String, dynamic> json) {
  return _jsonInt(json['imagen_version']) ??
      _jsonInt(json['foto_version']) ??
      _jsonInt(json['image_version']);
}

// ─── Vacaciones ───────────────────────────────────────────────────────────────

class VacacionItem {
  VacacionItem({
    required this.id,
    this.empleadoId,
    this.fechaDesde,
    this.fechaHasta,
    this.observaciones,
  });

  final int id;
  final int? empleadoId;
  final String? fechaDesde;
  final String? fechaHasta;
  final String? observaciones;

  factory VacacionItem.fromJson(Map<String, dynamic> json) {
    return VacacionItem(
      id: _jsonInt(json['id']) ?? 0,
      empleadoId: _jsonInt(json['empleado_id']),
      fechaDesde: _jsonString(json['fecha_desde']),
      fechaHasta: _jsonString(json['fecha_hasta']),
      observaciones: _jsonString(json['observaciones']),
    );
  }
}

class VacacionesPageResult {
  VacacionesPageResult({
    required this.items,
    required this.page,
    required this.perPage,
    required this.total,
  });

  final List<VacacionItem> items;
  final int page;
  final int perPage;
  final int total;

  factory VacacionesPageResult.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = <VacacionItem>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map<String, dynamic>) {
          items.add(VacacionItem.fromJson(raw));
        } else if (raw is Map) {
          items.add(VacacionItem.fromJson(Map<String, dynamic>.from(raw)));
        }
      }
    }
    return VacacionesPageResult(
      items: items,
      page: _jsonInt(json['page']) ?? 1,
      perPage: _jsonInt(json['per_page']) ?? 20,
      total: _jsonInt(json['total']) ?? items.length,
    );
  }
}

// ─── Francos ──────────────────────────────────────────────────────────────────

class VacacionesEmpleadoResumen {
  const VacacionesEmpleadoResumen({this.id, this.dni, this.nombre});

  final int? id;
  final String? dni;
  final String? nombre;

  factory VacacionesEmpleadoResumen.fromJson(Map<String, dynamic> json) {
    return VacacionesEmpleadoResumen(
      id: _jsonInt(json['id']),
      dni: _jsonString(json['dni']),
      nombre: _jsonString(json['nombre']),
    );
  }
}

class VacacionesDesgloseDia {
  const VacacionesDesgloseDia({required this.concepto, required this.dias});
  final String concepto;
  final double dias;

  factory VacacionesDesgloseDia.fromJson(Map<String, dynamic> json) {
    return VacacionesDesgloseDia(
      concepto: _jsonString(json['concepto']) ?? '',
      dias: _jsonDouble(json['dias']) ?? 0,
    );
  }
}

class VacacionesSaldoResumen {
  const VacacionesSaldoResumen({
    this.fechaIngreso,
    required this.antiguedadAl3112,
    required this.diasHabilesAnio,
    required this.diasTrabajadosAnio,
    required this.calculoProporcional,
    required this.diasBase,
    required this.diasCompensatorios,
    required this.diasAjustes,
    required this.diasTomados,
    required this.diasPendientes,
    required this.diasCorresponden,
    required this.diasDisponibles,
    required this.diasDisponiblesConPendientes,
    this.desgloseCorresponde = const [],
    this.diasTrabajadosPorcentaje,
    this.umbralProporcionalPct = 50.0,
    this.diasHabilesAnioTotal,
    this.diasHabilesEvaluados,
    this.fechaEvaluacionTrabajo,
    this.aplicaControlProporcional = false,
  });

  final String? fechaIngreso;
  final int antiguedadAl3112;
  final int diasHabilesAnio;
  final int diasTrabajadosAnio;
  final bool calculoProporcional;
  final double diasBase;
  final double diasCompensatorios;
  final double diasAjustes;
  final double diasTomados;
  final double diasPendientes;
  final double diasCorresponden;
  final double diasDisponibles;
  final double diasDisponiblesConPendientes;
  final List<VacacionesDesgloseDia> desgloseCorresponde;
  final double? diasTrabajadosPorcentaje;
  final double umbralProporcionalPct;
  final int? diasHabilesAnioTotal;
  final int? diasHabilesEvaluados;
  final String? fechaEvaluacionTrabajo;
  final bool aplicaControlProporcional;

  factory VacacionesSaldoResumen.fromJson(Map<String, dynamic> json) {
    final rawDesglose = json['desglose_corresponde'];
    final desglose = <VacacionesDesgloseDia>[];
    if (rawDesglose is List) {
      for (final item in rawDesglose) {
        if (item is Map) {
          desglose.add(
            VacacionesDesgloseDia.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }
    return VacacionesSaldoResumen(
      fechaIngreso: _jsonString(json['fecha_ingreso']),
      antiguedadAl3112: _jsonInt(json['antiguedad_al_31_12']) ?? 0,
      diasHabilesAnio: _jsonInt(json['dias_habiles_anio']) ?? 0,
      diasTrabajadosAnio: _jsonInt(json['dias_trabajados_anio']) ?? 0,
      calculoProporcional: _jsonBool(json['calculo_proporcional']) ?? false,
      diasBase: _jsonDouble(json['dias_base']) ?? 0,
      diasCompensatorios: _jsonDouble(json['dias_compensatorios']) ?? 0,
      diasAjustes: _jsonDouble(json['dias_ajustes']) ?? 0,
      diasTomados: _jsonDouble(json['dias_tomados']) ?? 0,
      diasPendientes: _jsonDouble(json['dias_pendientes']) ?? 0,
      diasCorresponden: _jsonDouble(json['dias_corresponden']) ?? 0,
      diasDisponibles: _jsonDouble(json['dias_disponibles']) ?? 0,
      diasDisponiblesConPendientes:
          _jsonDouble(json['dias_disponibles_con_pendientes']) ?? 0,
      desgloseCorresponde: desglose,
      diasTrabajadosPorcentaje: _jsonDouble(json['dias_trabajados_porcentaje']),
      umbralProporcionalPct:
          _jsonDouble(json['umbral_proporcional_pct']) ?? 50.0,
      diasHabilesAnioTotal: _jsonInt(json['dias_habiles_anio_total']),
      diasHabilesEvaluados: _jsonInt(json['dias_habiles_evaluados']),
      fechaEvaluacionTrabajo: _jsonString(json['fecha_evaluacion_trabajo']),
      aplicaControlProporcional:
          _jsonBool(json['aplica_control_proporcional']) ?? false,
    );
  }
}

class VacacionesResumenResponse {
  const VacacionesResumenResponse({
    required this.ok,
    required this.anio,
    required this.empleado,
    required this.vacaciones,
  });

  final bool ok;
  final int anio;
  final VacacionesEmpleadoResumen empleado;
  final VacacionesSaldoResumen vacaciones;

  factory VacacionesResumenResponse.fromJson(Map<String, dynamic> json) {
    final rawEmpleado = json['empleado'];
    final rawVacaciones = json['vacaciones'];
    return VacacionesResumenResponse(
      ok: _jsonBool(json['ok']) ?? true,
      anio: _jsonInt(json['anio']) ?? DateTime.now().year,
      empleado: rawEmpleado is Map
          ? VacacionesEmpleadoResumen.fromJson(
              Map<String, dynamic>.from(rawEmpleado),
            )
          : const VacacionesEmpleadoResumen(),
      vacaciones: rawVacaciones is Map
          ? VacacionesSaldoResumen.fromJson(
              Map<String, dynamic>.from(rawVacaciones),
            )
          : const VacacionesSaldoResumen(
              antiguedadAl3112: 0,
              diasHabilesAnio: 0,
              diasTrabajadosAnio: 0,
              calculoProporcional: false,
              diasBase: 0,
              diasCompensatorios: 0,
              diasAjustes: 0,
              diasTomados: 0,
              diasPendientes: 0,
              diasCorresponden: 0,
              diasDisponibles: 0,
              diasDisponiblesConPendientes: 0,
            ),
    );
  }
}

class VacacionesMovimiento {
  const VacacionesMovimiento({
    required this.id,
    this.tipo,
    required this.dias,
    this.fechaDesde,
    this.fechaHasta,
    this.estado,
    this.observacion,
    this.esReversion = false,
    this.afectaSaldo = true,
  });

  final int id;
  final String? tipo;
  final double dias;
  final String? fechaDesde;
  final String? fechaHasta;
  final String? estado;
  final String? observacion;
  final bool esReversion;
  final bool afectaSaldo;

  factory VacacionesMovimiento.fromJson(Map<String, dynamic> json) {
    return VacacionesMovimiento(
      id: _jsonInt(json['id']) ?? 0,
      tipo: _jsonString(json['tipo']),
      dias: _jsonDouble(json['dias']) ?? 0,
      fechaDesde: _jsonString(json['fecha_desde']),
      fechaHasta: _jsonString(json['fecha_hasta']),
      estado: _jsonString(json['estado']),
      observacion: _jsonString(json['observacion']),
      esReversion: _jsonBool(json['es_reversion']) ?? false,
      afectaSaldo: _jsonBool(json['afecta_saldo']) ?? true,
    );
  }
}

class VacacionesMovimientosResponse {
  const VacacionesMovimientosResponse({
    required this.ok,
    required this.anio,
    required this.movimientos,
  });

  final bool ok;
  final int anio;
  final List<VacacionesMovimiento> movimientos;

  factory VacacionesMovimientosResponse.fromJson(Map<String, dynamic> json) {
    final rawItems = json['movimientos'];
    final items = <VacacionesMovimiento>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map) {
          items.add(
            VacacionesMovimiento.fromJson(Map<String, dynamic>.from(raw)),
          );
        }
      }
    }
    return VacacionesMovimientosResponse(
      ok: _jsonBool(json['ok']) ?? true,
      anio: _jsonInt(json['anio']) ?? DateTime.now().year,
      movimientos: items,
    );
  }
}

class VacacionesSolicitud {
  const VacacionesSolicitud({
    required this.id,
    required this.diasSolicitados,
    this.estado,
    this.fechaDesde,
    this.fechaHasta,
  });

  final int id;
  final int diasSolicitados;
  final String? estado;
  final String? fechaDesde;
  final String? fechaHasta;

  factory VacacionesSolicitud.fromJson(Map<String, dynamic> json) {
    return VacacionesSolicitud(
      id: _jsonInt(json['id']) ?? 0,
      diasSolicitados: _jsonInt(json['dias_solicitados']) ?? 0,
      estado: _jsonString(json['estado']),
      fechaDesde: _jsonString(json['fecha_desde']),
      fechaHasta: _jsonString(json['fecha_hasta']),
    );
  }
}

class VacacionesSolicitudResponse {
  const VacacionesSolicitudResponse({
    required this.ok,
    this.message,
    required this.solicitud,
  });

  final bool ok;
  final String? message;
  final VacacionesSolicitud solicitud;

  factory VacacionesSolicitudResponse.fromJson(Map<String, dynamic> json) {
    final rawSolicitud = json['solicitud'];
    return VacacionesSolicitudResponse(
      ok: _jsonBool(json['ok']) ?? true,
      message: _jsonString(json['message']),
      solicitud: rawSolicitud is Map
          ? VacacionesSolicitud.fromJson(
              Map<String, dynamic>.from(rawSolicitud),
            )
          : const VacacionesSolicitud(id: 0, diasSolicitados: 0),
    );
  }
}

class FrancoItem {
  FrancoItem({required this.id, this.empleadoId, this.fecha, this.motivo});

  final int id;
  final int? empleadoId;
  final String? fecha;
  final String? motivo;

  factory FrancoItem.fromJson(Map<String, dynamic> json) {
    return FrancoItem(
      id: _jsonInt(json['id']) ?? 0,
      empleadoId: _jsonInt(json['empleado_id']),
      fecha: _jsonString(json['fecha']),
      motivo: _jsonString(json['motivo']),
    );
  }
}

class FrancosPageResult {
  FrancosPageResult({
    required this.items,
    required this.page,
    required this.perPage,
    required this.total,
  });

  final List<FrancoItem> items;
  final int page;
  final int perPage;
  final int total;

  factory FrancosPageResult.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = <FrancoItem>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map<String, dynamic>) {
          items.add(FrancoItem.fromJson(raw));
        } else if (raw is Map) {
          items.add(FrancoItem.fromJson(Map<String, dynamic>.from(raw)));
        }
      }
    }
    return FrancosPageResult(
      items: items,
      page: _jsonInt(json['page']) ?? 1,
      perPage: _jsonInt(json['per_page']) ?? 20,
      total: _jsonInt(json['total']) ?? items.length,
    );
  }
}

// ─── Legajo ───────────────────────────────────────────────────────────────────

class LegajoEventoItem {
  LegajoEventoItem({
    required this.id,
    this.empresaId,
    this.empleadoId,
    this.tipoId,
    this.tipoCodigo,
    this.tipoNombre,
    this.fechaEvento,
    this.fechaDesde,
    this.fechaHasta,
    this.titulo,
    this.descripcion,
    this.estado,
    this.severidad,
    this.justificacionId,
    this.createdAt,
    this.updatedAt,
  });

  final int id;
  final int? empresaId;
  final int? empleadoId;
  final int? tipoId;
  final String? tipoCodigo;
  final String? tipoNombre;
  final String? fechaEvento;
  final String? fechaDesde;
  final String? fechaHasta;
  final String? titulo;
  final String? descripcion;
  final String? estado;
  final String? severidad;
  final int? justificacionId;
  final String? createdAt;
  final String? updatedAt;

  factory LegajoEventoItem.fromJson(Map<String, dynamic> json) {
    return LegajoEventoItem(
      id: _jsonInt(json['id']) ?? 0,
      empresaId: _jsonInt(json['empresa_id']),
      empleadoId: _jsonInt(json['empleado_id']),
      tipoId: _jsonInt(json['tipo_id']),
      tipoCodigo: _jsonString(json['tipo_codigo']),
      tipoNombre: _jsonString(json['tipo_nombre']),
      fechaEvento: _jsonString(json['fecha_evento']),
      fechaDesde: _jsonString(json['fecha_desde']),
      fechaHasta: _jsonString(json['fecha_hasta']),
      titulo: _jsonString(json['titulo']),
      descripcion: _jsonString(json['descripcion']),
      estado: _jsonString(json['estado']),
      severidad: _jsonString(json['severidad']),
      justificacionId: _jsonInt(json['justificacion_id']),
      createdAt: _jsonString(json['created_at']),
      updatedAt: _jsonString(json['updated_at']),
    );
  }
}

class LegajoTipoEventoItem {
  const LegajoTipoEventoItem({
    required this.id,
    required this.codigo,
    required this.nombre,
    required this.requiereRangoFechas,
    required this.permiteAdjuntos,
    required this.activo,
  });

  final int id;
  final String codigo;
  final String nombre;
  final bool requiereRangoFechas;
  final bool permiteAdjuntos;
  final bool activo;

  factory LegajoTipoEventoItem.fromJson(Map<String, dynamic> json) {
    return LegajoTipoEventoItem(
      id: _jsonInt(json['id']) ?? 0,
      codigo: _jsonString(json['codigo']) ?? '',
      nombre: _jsonString(json['nombre']) ?? '',
      requiereRangoFechas: _jsonBool(json['requiere_rango_fechas']) ?? false,
      permiteAdjuntos: _jsonBool(json['permite_adjuntos']) ?? false,
      activo: _jsonBool(json['activo']) ?? false,
    );
  }
}

class LegajoTiposEventoResponse {
  const LegajoTiposEventoResponse({
    required this.ok,
    required this.items,
    required this.total,
  });

  final bool ok;
  final List<LegajoTipoEventoItem> items;
  final int total;

  factory LegajoTiposEventoResponse.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = <LegajoTipoEventoItem>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map<String, dynamic>) {
          items.add(LegajoTipoEventoItem.fromJson(raw));
        } else if (raw is Map) {
          items.add(
            LegajoTipoEventoItem.fromJson(Map<String, dynamic>.from(raw)),
          );
        }
      }
    }
    return LegajoTiposEventoResponse(
      ok: _jsonBool(json['ok']) ?? true,
      items: items,
      total: _jsonInt(json['total']) ?? items.length,
    );
  }
}

class LegajoResumenResponse {
  const LegajoResumenResponse({
    required this.ok,
    required this.periodo,
    required this.resumen,
  });

  final bool ok;
  final DashboardPeriodo periodo;
  final LegajoStats resumen;

  factory LegajoResumenResponse.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic> sub(String key) {
      final value = json[key];
      if (value is Map<String, dynamic>) return value;
      if (value is Map) return Map<String, dynamic>.from(value);
      return {};
    }

    return LegajoResumenResponse(
      ok: _jsonBool(json['ok']) ?? true,
      periodo: DashboardPeriodo.fromJson(sub('periodo')),
      resumen: LegajoStats.fromJson(sub('resumen')),
    );
  }
}

class LegajoEventosPageResult {
  LegajoEventosPageResult({
    required this.items,
    required this.page,
    required this.perPage,
    required this.total,
    this.hasMore = false,
    this.ok = true,
  });

  final bool ok;
  final List<LegajoEventoItem> items;
  final int page;
  final int perPage;
  final int total;
  final bool hasMore;

  factory LegajoEventosPageResult.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = <LegajoEventoItem>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map<String, dynamic>) {
          items.add(LegajoEventoItem.fromJson(raw));
        } else if (raw is Map) {
          items.add(LegajoEventoItem.fromJson(Map<String, dynamic>.from(raw)));
        }
      }
    }
    final pagination = json['pagination'];
    final paginationMap = pagination is Map<String, dynamic>
        ? pagination
        : pagination is Map
        ? Map<String, dynamic>.from(pagination)
        : const <String, dynamic>{};
    return LegajoEventosPageResult(
      ok: _jsonBool(json['ok']) ?? true,
      items: items,
      page: _jsonInt(json['page']) ?? _jsonInt(paginationMap['page']) ?? 1,
      perPage:
          _jsonInt(json['per_page']) ??
          _jsonInt(paginationMap['per_page']) ??
          20,
      total:
          _jsonInt(json['total']) ??
          _jsonInt(paginationMap['total']) ??
          items.length,
      hasMore: _jsonBool(paginationMap['has_more']) ?? false,
    );
  }
}

class LegajoHistorialPorTipoItem {
  const LegajoHistorialPorTipoItem({
    required this.tipoId,
    required this.codigo,
    required this.nombre,
    required this.total,
    required this.vigentes,
    this.ultimaFecha,
  });

  final int tipoId;
  final String codigo;
  final String nombre;
  final int total;
  final int vigentes;
  final String? ultimaFecha;

  factory LegajoHistorialPorTipoItem.fromJson(Map<String, dynamic> json) {
    return LegajoHistorialPorTipoItem(
      tipoId: _jsonInt(json['tipo_id']) ?? 0,
      codigo: _jsonString(json['codigo']) ?? '',
      nombre: _jsonString(json['nombre']) ?? '',
      total: _jsonInt(json['total']) ?? 0,
      vigentes: _jsonInt(json['vigentes']) ?? 0,
      ultimaFecha: _jsonString(json['ultima_fecha']),
    );
  }
}

class LegajoEventosAdminPermisosResponse {
  const LegajoEventosAdminPermisosResponse({
    required this.ok,
    required this.puedeCargar,
    this.permiso,
    this.alcance,
  });

  final bool ok;
  final bool puedeCargar;
  final String? permiso;
  final String? alcance;

  factory LegajoEventosAdminPermisosResponse.fromJson(
    Map<String, dynamic> json,
  ) {
    return LegajoEventosAdminPermisosResponse(
      ok: _jsonBool(json['ok']) ?? true,
      puedeCargar: _jsonBool(json['puede_cargar']) ?? false,
      permiso: _jsonString(json['permiso']),
      alcance: _jsonString(json['alcance']),
    );
  }
}

class LegajoEventosAdminEmpleadoItem {
  const LegajoEventosAdminEmpleadoItem({
    required this.id,
    this.empresaId,
    this.legajo,
    this.dni,
    this.apellido,
    this.nombre,
    this.displayName,
    this.empresaNombre,
    this.sucursalId,
    this.sucursalNombre,
    this.sectorId,
    this.sectorNombre,
  });

  final int id;
  final int? empresaId;
  final String? legajo;
  final String? dni;
  final String? apellido;
  final String? nombre;
  final String? displayName;
  final String? empresaNombre;
  final int? sucursalId;
  final String? sucursalNombre;
  final int? sectorId;
  final String? sectorNombre;

  String get title {
    final value = displayName?.trim();
    if (value != null && value.isNotEmpty) return value;
    return '${apellido ?? ''} ${nombre ?? ''}'.trim();
  }

  String get subtitle {
    final parts = <String>[
      if ((legajo ?? '').trim().isNotEmpty) 'Legajo ${legajo!.trim()}',
      if ((dni ?? '').trim().isNotEmpty) 'DNI ${dni!.trim()}',
      if ((sectorNombre ?? '').trim().isNotEmpty) sectorNombre!.trim(),
    ];
    return parts.join(' | ');
  }

  factory LegajoEventosAdminEmpleadoItem.fromJson(Map<String, dynamic> json) {
    return LegajoEventosAdminEmpleadoItem(
      id: _jsonInt(json['id']) ?? 0,
      empresaId: _jsonInt(json['empresa_id']),
      legajo: _jsonString(json['legajo']),
      dni: _jsonString(json['dni']),
      apellido: _jsonString(json['apellido']),
      nombre: _jsonString(json['nombre']),
      displayName: _jsonString(json['display_name']),
      empresaNombre: _jsonString(json['empresa_nombre']),
      sucursalId: _jsonInt(json['sucursal_id']),
      sucursalNombre: _jsonString(json['sucursal_nombre']),
      sectorId: _jsonInt(json['sector_id']),
      sectorNombre: _jsonString(json['sector_nombre']),
    );
  }
}

class LegajoEventosAdminEmpleadosResult {
  const LegajoEventosAdminEmpleadosResult({
    required this.ok,
    required this.items,
    required this.total,
    required this.page,
    required this.perPage,
    this.alcance,
  });

  final bool ok;
  final List<LegajoEventosAdminEmpleadoItem> items;
  final int total;
  final int page;
  final int perPage;
  final String? alcance;

  factory LegajoEventosAdminEmpleadosResult.fromJson(
    Map<String, dynamic> json,
  ) {
    final rawItems = json['items'];
    final items = <LegajoEventosAdminEmpleadoItem>[];
    if (rawItems is List) {
      for (final raw in rawItems) {
        if (raw is Map<String, dynamic>) {
          items.add(LegajoEventosAdminEmpleadoItem.fromJson(raw));
        } else if (raw is Map) {
          items.add(
            LegajoEventosAdminEmpleadoItem.fromJson(
              Map<String, dynamic>.from(raw),
            ),
          );
        }
      }
    }
    return LegajoEventosAdminEmpleadosResult(
      ok: _jsonBool(json['ok']) ?? true,
      items: items,
      total: _jsonInt(json['total']) ?? items.length,
      page: _jsonInt(json['page']) ?? 1,
      perPage: _jsonInt(json['per_page']) ?? 20,
      alcance: _jsonString(json['alcance']),
    );
  }
}

class LegajoEventosAdminTiposResponse {
  const LegajoEventosAdminTiposResponse({
    required this.ok,
    required this.items,
    required this.total,
  });

  final bool ok;
  final List<LegajoTipoEventoItem> items;
  final int total;

  factory LegajoEventosAdminTiposResponse.fromJson(Map<String, dynamic> json) {
    final base = LegajoTiposEventoResponse.fromJson(json);
    return LegajoEventosAdminTiposResponse(
      ok: base.ok,
      items: base.items,
      total: base.total,
    );
  }
}

// ─── QR ───────────────────────────────────────────────────────────────────────

class GenerarQrResponse {
  const GenerarQrResponse({
    required this.accion,
    required this.scope,
    required this.tipoMarca,
    required this.vigenciaSegundos,
    this.empresaId,
    this.empleadoId,
    this.expiraAt,
    this.qrToken,
    this.qrPngBase64,
  });

  final String accion;
  final String scope;
  final String tipoMarca;
  final int vigenciaSegundos;
  final int? empresaId;
  final int? empleadoId;
  final String? expiraAt;
  final String? qrToken;
  final String? qrPngBase64;

  factory GenerarQrResponse.fromJson(Map<String, dynamic> json) {
    return GenerarQrResponse(
      accion: _jsonString(json['accion']) ?? 'auto',
      scope: _jsonString(json['scope']) ?? 'empresa',
      tipoMarca: _jsonString(json['tipo_marca']) ?? 'jornada',
      vigenciaSegundos: _jsonInt(json['vigencia_segundos']) ?? 2592000,
      empresaId: _jsonInt(json['empresa_id']),
      empleadoId: _jsonInt(json['empleado_id']),
      expiraAt: _jsonString(json['expira_at']),
      qrToken: _jsonString(json['qr_token']),
      qrPngBase64: _jsonString(json['qr_png_base64']),
    );
  }
}

// ─── Horarios ─────────────────────────────────────────────────────────────────

class AsignacionHorario {
  AsignacionHorario({
    required this.id,
    this.horarioId,
    this.horarioNombre,
    this.fechaDesde,
    this.fechaHasta,
  });

  final int id;
  final int? horarioId;
  final String? horarioNombre;
  final String? fechaDesde;
  final String? fechaHasta;

  factory AsignacionHorario.fromJson(Map<String, dynamic> json) {
    return AsignacionHorario(
      id: _jsonInt(json['id']) ?? 0,
      horarioId: _jsonInt(json['horario_id']),
      horarioNombre: _jsonString(json['horario_nombre']),
      fechaDesde: _jsonString(json['fecha_desde']),
      fechaHasta: _jsonString(json['fecha_hasta']),
    );
  }
}

class HorarioActualResponse {
  HorarioActualResponse({this.asignacion, this.dias = const []});

  final AsignacionHorario? asignacion;
  final List<int> dias;

  factory HorarioActualResponse.fromJson(Map<String, dynamic> json) {
    final rawAsignacion = json['asignacion'];
    AsignacionHorario? asignacion;
    if (rawAsignacion is Map<String, dynamic>) {
      asignacion = AsignacionHorario.fromJson(rawAsignacion);
    } else if (rawAsignacion is Map) {
      asignacion = AsignacionHorario.fromJson(
        Map<String, dynamic>.from(rawAsignacion),
      );
    }

    final rawDias = json['dias'];
    final dias = <int>[];
    if (rawDias is List) {
      for (final d in rawDias) {
        if (d is Map) {
          final n = _jsonInt(d['dia_semana']);
          if (n != null) dias.add(n);
        }
      }
    }

    return HorarioActualResponse(asignacion: asignacion, dias: dias);
  }
}

// ─── KPIs Sectoriales ────────────────────────────────────────────────────────

class KpiSectorialItem {
  KpiSectorialItem({
    required this.kpiId,
    required this.codigo,
    required this.nombre,
    this.unidad,
    this.tipoAcumulacion,
    this.mayorEsMejor = true,
    this.condicion,
    this.condicionSimbolo,
    required this.objetivoAnual,
    this.valorMin,
    this.valorMax,
    required this.resultadoAcumulado,
    required this.progresoPct,
    required this.progresoEsperadoPct,
    required this.semaforo,
    this.recomendacion,
  });

  final int kpiId;
  final String codigo;
  final String nombre;
  final String? unidad;
  final String? tipoAcumulacion;
  final bool mayorEsMejor;
  final String? condicion; // gte | lte | eq | between
  final String? condicionSimbolo; // ≥ | ≤ | = | entre
  final double objetivoAnual;
  final double? valorMin;
  final double? valorMax;
  final double resultadoAcumulado;
  final double progresoPct;
  final double progresoEsperadoPct;
  final String semaforo; // verde | amarillo | rojo | gris
  final String? recomendacion;

  bool get isBetween => condicion == 'between';

  factory KpiSectorialItem.fromJson(Map<String, dynamic> json) {
    return KpiSectorialItem(
      kpiId: _jsonInt(json['kpi_id']) ?? 0,
      codigo: _jsonString(json['codigo']) ?? '',
      nombre: _jsonString(json['nombre']) ?? '',
      unidad: _jsonString(json['unidad']),
      tipoAcumulacion: _jsonString(json['tipo_acumulacion']),
      mayorEsMejor: json['mayor_es_mejor'] != false,
      condicion: _jsonString(json['condicion']),
      condicionSimbolo: _jsonString(json['condicion_simbolo']),
      objetivoAnual: _jsonDouble(json['objetivo_anual']) ?? 0,
      valorMin: _jsonDouble(json['valor_min']),
      valorMax: _jsonDouble(json['valor_max']),
      resultadoAcumulado: _jsonDouble(json['resultado_acumulado']) ?? 0,
      progresoPct: _jsonDouble(json['progreso_pct']) ?? 0,
      progresoEsperadoPct: _jsonDouble(json['progreso_esperado_pct']) ?? 0,
      semaforo: _jsonString(json['semaforo']) ?? 'gris',
      recomendacion: _jsonString(json['recomendacion']),
    );
  }
}

class KpisSectorialSector {
  KpisSectorialSector({this.id, this.nombre});

  final int? id;
  final String? nombre;

  factory KpisSectorialSector.fromJson(Map<String, dynamic> json) {
    return KpisSectorialSector(
      id: _jsonInt(json['id']),
      nombre: _jsonString(json['nombre']),
    );
  }
}

class KpisSectorialResponse {
  KpisSectorialResponse({
    required this.anio,
    required this.sector,
    required this.kpis,
  });

  final int anio;
  final KpisSectorialSector sector;
  final List<KpiSectorialItem> kpis;

  factory KpisSectorialResponse.fromJson(Map<String, dynamic> json) {
    final rawSector = json['sector'];
    final sector = rawSector is Map
        ? KpisSectorialSector.fromJson(Map<String, dynamic>.from(rawSector))
        : KpisSectorialSector(id: null, nombre: null);

    final rawKpis = json['kpis'];
    final kpis = <KpiSectorialItem>[];
    if (rawKpis is List) {
      for (final k in rawKpis) {
        if (k is Map) {
          kpis.add(KpiSectorialItem.fromJson(Map<String, dynamic>.from(k)));
        }
      }
    }

    return KpisSectorialResponse(
      anio: _jsonInt(json['anio']) ?? 0,
      sector: sector,
      kpis: kpis,
    );
  }
}

// --- KPIs sectoriales resumen models ----------------------------------------

class KpisSectorResumenResponse {
  KpisSectorResumenResponse({
    required this.anio,
    required this.sector,
    required this.vistaActual,
    this.ultimoCargado,
    required this.mesesCerrados,
    required this.limitMeses,
    this.seriesDiaria,
  });

  final int anio;
  final KpisSectorialSector sector;
  final KpisSectorVistaActual vistaActual;
  final KpiSectorUltimoCargado? ultimoCargado;
  final List<KpisSectorMesCerrado> mesesCerrados;
  final int limitMeses;
  final List<KpiSectorSerieDiaria>? seriesDiaria;

  List<KpiSectorialItem> get kpis => vistaActual.kpis;

  List<KpiSectorMesItem> historyFor(int kpiId) {
    final items = <KpiSectorMesItem>[];
    for (final mes in mesesCerrados) {
      for (final kpi in mes.kpis) {
        if (kpi.kpiId == kpiId) {
          items.add(kpi);
        }
      }
    }
    return items;
  }

  factory KpisSectorResumenResponse.fromJson(Map<String, dynamic> json) {
    final rawSector = json['sector'];
    final sector = rawSector is Map
        ? KpisSectorialSector.fromJson(Map<String, dynamic>.from(rawSector))
        : KpisSectorialSector(id: null, nombre: null);

    final rawVista = json['vista_actual'];
    final vistaActual = rawVista is Map
        ? KpisSectorVistaActual.fromJson(Map<String, dynamic>.from(rawVista))
        : KpisSectorVistaActual.fromJson(json);

    final rawUltimo = json['ultimo_cargado'];
    final ultimoCargado = rawUltimo is Map
        ? KpiSectorUltimoCargado.fromJson(Map<String, dynamic>.from(rawUltimo))
        : null;

    final meses = <KpisSectorMesCerrado>[];
    final rawMeses = json['meses_cerrados'];
    if (rawMeses is List) {
      for (final item in rawMeses) {
        if (item is Map) {
          meses.add(
            KpisSectorMesCerrado.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }

    final rawMeta = json['meta'];
    final meta = rawMeta is Map ? Map<String, dynamic>.from(rawMeta) : null;

    final seriesDiaria = <KpiSectorSerieDiaria>[];
    final rawSeries = json['series_diaria'];
    if (rawSeries is List) {
      for (final item in rawSeries) {
        if (item is Map) {
          seriesDiaria.add(
            KpiSectorSerieDiaria.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }

    return KpisSectorResumenResponse(
      anio: _jsonInt(json['anio']) ?? 0,
      sector: sector,
      vistaActual: vistaActual,
      ultimoCargado: ultimoCargado,
      mesesCerrados: meses,
      limitMeses: _jsonInt(meta?['limit_meses']) ?? meses.length,
      seriesDiaria: seriesDiaria.isEmpty ? null : seriesDiaria,
    );
  }
}

class KpisSectorVistaActual {
  const KpisSectorVistaActual({required this.kpis});

  final List<KpiSectorialItem> kpis;

  factory KpisSectorVistaActual.fromJson(Map<String, dynamic> json) {
    final kpis = <KpiSectorialItem>[];
    final rawKpis = json['kpis'];
    if (rawKpis is List) {
      for (final item in rawKpis) {
        if (item is Map) {
          kpis.add(KpiSectorialItem.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }
    return KpisSectorVistaActual(kpis: kpis);
  }
}

class KpiSectorUltimoCargado {
  const KpiSectorUltimoCargado({
    required this.kpiId,
    required this.codigo,
    required this.nombre,
    this.unidad,
    this.tipoAcumulacion,
    this.mayorEsMejor = true,
    this.condicion,
    this.condicionSimbolo,
    required this.objetivoAnual,
    required this.objetivoPeriodo,
    this.valorMin,
    this.valorMax,
    required this.resultado,
    required this.valor,
    required this.progresoPct,
    required this.semaforo,
    this.recomendacion,
    this.fechaResultado,
    this.cargadoAt,
  });

  final int kpiId;
  final String codigo;
  final String nombre;
  final String? unidad;
  final String? tipoAcumulacion;
  final bool mayorEsMejor;
  final String? condicion;
  final String? condicionSimbolo;
  final double objetivoAnual;
  final double objetivoPeriodo;
  final double? valorMin;
  final double? valorMax;
  final double resultado;
  final double valor;
  final double progresoPct;
  final String semaforo;
  final String? recomendacion;
  final String? fechaResultado;
  final String? cargadoAt;

  factory KpiSectorUltimoCargado.fromJson(Map<String, dynamic> json) {
    final resultado =
        _jsonDouble(json['resultado']) ?? _jsonDouble(json['valor']) ?? 0;
    return KpiSectorUltimoCargado(
      kpiId: _jsonInt(json['kpi_id']) ?? 0,
      codigo: _jsonString(json['codigo']) ?? '',
      nombre: _jsonString(json['nombre']) ?? '',
      unidad: _jsonString(json['unidad']),
      tipoAcumulacion: _jsonString(json['tipo_acumulacion']),
      mayorEsMejor: json['mayor_es_mejor'] != false,
      condicion: _jsonString(json['condicion']),
      condicionSimbolo: _jsonString(json['condicion_simbolo']),
      objetivoAnual: _jsonDouble(json['objetivo_anual']) ?? 0,
      objetivoPeriodo: _jsonDouble(json['objetivo_periodo']) ?? 0,
      valorMin: _jsonDouble(json['valor_min']),
      valorMax: _jsonDouble(json['valor_max']),
      resultado: resultado,
      valor: _jsonDouble(json['valor']) ?? resultado,
      progresoPct: _jsonDouble(json['progreso_pct']) ?? 0,
      semaforo: _jsonString(json['semaforo']) ?? 'gris',
      recomendacion: _jsonString(json['recomendacion']),
      fechaResultado: _jsonString(json['fecha_resultado']),
      cargadoAt: _jsonString(json['cargado_at']),
    );
  }
}

class KpisSectorMesCerrado {
  const KpisSectorMesCerrado({
    required this.periodo,
    required this.periodoYear,
    required this.periodoMonth,
    this.mesNombre,
    this.desde,
    this.hasta,
    this.cerrado = true,
    required this.resumen,
    required this.kpis,
  });

  final String periodo;
  final int periodoYear;
  final int periodoMonth;
  final String? mesNombre;
  final String? desde;
  final String? hasta;
  final bool cerrado;
  final KpisSectorMesResumen resumen;
  final List<KpiSectorMesItem> kpis;

  factory KpisSectorMesCerrado.fromJson(Map<String, dynamic> json) {
    final rawResumen = json['resumen'];
    final resumen = rawResumen is Map
        ? KpisSectorMesResumen.fromJson(Map<String, dynamic>.from(rawResumen))
        : const KpisSectorMesResumen();

    final kpis = <KpiSectorMesItem>[];
    final rawKpis = json['kpis'];
    if (rawKpis is List) {
      for (final item in rawKpis) {
        if (item is Map) {
          kpis.add(KpiSectorMesItem.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }

    return KpisSectorMesCerrado(
      periodo: _jsonString(json['periodo']) ?? '',
      periodoYear: _jsonInt(json['periodo_year']) ?? 0,
      periodoMonth: _jsonInt(json['periodo_month']) ?? 0,
      mesNombre: _jsonString(json['mes_nombre']),
      desde: _jsonString(json['desde']),
      hasta: _jsonString(json['hasta']),
      cerrado: _jsonBool(json['cerrado']) ?? true,
      resumen: resumen,
      kpis: kpis,
    );
  }
}

class KpisSectorMesResumen {
  const KpisSectorMesResumen({
    this.total = 0,
    this.verde = 0,
    this.amarillo = 0,
    this.rojo = 0,
    this.gris = 0,
  });

  final int total;
  final int verde;
  final int amarillo;
  final int rojo;
  final int gris;

  factory KpisSectorMesResumen.fromJson(Map<String, dynamic> json) {
    return KpisSectorMesResumen(
      total: _jsonInt(json['total']) ?? 0,
      verde: _jsonInt(json['verde']) ?? 0,
      amarillo: _jsonInt(json['amarillo']) ?? 0,
      rojo: _jsonInt(json['rojo']) ?? 0,
      gris: _jsonInt(json['gris']) ?? 0,
    );
  }
}

class KpiSectorMesItem {
  const KpiSectorMesItem({
    required this.kpiId,
    required this.codigo,
    required this.nombre,
    this.unidad,
    this.tipoAcumulacion,
    this.mayorEsMejor = true,
    this.condicion,
    this.condicionSimbolo,
    required this.objetivoAnual,
    required this.objetivoMes,
    this.valorMin,
    this.valorMax,
    this.resultadoMes,
    required this.progresoPct,
    required this.semaforo,
    this.recomendacion,
    required this.registros,
    this.fechaUltimoResultado,
  });

  final int kpiId;
  final String codigo;
  final String nombre;
  final String? unidad;
  final String? tipoAcumulacion;
  final bool mayorEsMejor;
  final String? condicion;
  final String? condicionSimbolo;
  final double objetivoAnual;
  final double objetivoMes;
  final double? valorMin;
  final double? valorMax;
  final double? resultadoMes;
  final double progresoPct;
  final String semaforo;
  final String? recomendacion;
  final int registros;
  final String? fechaUltimoResultado;

  factory KpiSectorMesItem.fromJson(Map<String, dynamic> json) {
    return KpiSectorMesItem(
      kpiId: _jsonInt(json['kpi_id']) ?? 0,
      codigo: _jsonString(json['codigo']) ?? '',
      nombre: _jsonString(json['nombre']) ?? '',
      unidad: _jsonString(json['unidad']),
      tipoAcumulacion: _jsonString(json['tipo_acumulacion']),
      mayorEsMejor: json['mayor_es_mejor'] != false,
      condicion: _jsonString(json['condicion']),
      condicionSimbolo: _jsonString(json['condicion_simbolo']),
      objetivoAnual: _jsonDouble(json['objetivo_anual']) ?? 0,
      objetivoMes: _jsonDouble(json['objetivo_mes']) ?? 0,
      valorMin: _jsonDouble(json['valor_min']),
      valorMax: _jsonDouble(json['valor_max']),
      resultadoMes: _jsonDouble(json['resultado_mes']),
      progresoPct: _jsonDouble(json['progreso_pct']) ?? 0,
      semaforo: _jsonString(json['semaforo']) ?? 'gris',
      recomendacion: _jsonString(json['recomendacion']),
      registros: _jsonInt(json['registros']) ?? 0,
      fechaUltimoResultado: _jsonString(json['fecha_ultimo_resultado']),
    );
  }
}

// ─── KPIs sector — series diaria y snapshot por día ─────────────────────────

class KpiSectorPuntoDiario {
  const KpiSectorPuntoDiario({
    required this.fecha,
    this.resultadoDia,
    this.objetivoDia,
    this.resultadoAcumuladoAFecha,
    this.objetivoAcumuladoAFecha,
    required this.progresoDiaPct,
    required this.progresoAcumuladoPct,
    required this.semaforoDia,
    required this.semaforoAcumulado,
  });

  final String fecha;
  final double? resultadoDia;
  final double? objetivoDia;
  final double? resultadoAcumuladoAFecha;
  final double? objetivoAcumuladoAFecha;
  final double progresoDiaPct;
  final double progresoAcumuladoPct;
  final String semaforoDia;
  final String semaforoAcumulado;

  factory KpiSectorPuntoDiario.fromJson(Map<String, dynamic> json) {
    return KpiSectorPuntoDiario(
      fecha: _jsonString(json['fecha']) ?? '',
      resultadoDia: _jsonDouble(json['resultado_dia']),
      objetivoDia: _jsonDouble(json['objetivo_dia']),
      resultadoAcumuladoAFecha: _jsonDouble(
        json['resultado_acumulado_a_fecha'],
      ),
      objetivoAcumuladoAFecha: _jsonDouble(json['objetivo_acumulado_a_fecha']),
      progresoDiaPct: _jsonDouble(json['progreso_dia_pct']) ?? 0,
      progresoAcumuladoPct: _jsonDouble(json['progreso_acumulado_pct']) ?? 0,
      semaforoDia: _jsonString(json['semaforo_dia']) ?? 'gris',
      semaforoAcumulado: _jsonString(json['semaforo_acumulado']) ?? 'gris',
    );
  }
}

class KpiSectorSerieDiaria {
  const KpiSectorSerieDiaria({
    required this.kpiId,
    required this.codigo,
    required this.nombre,
    this.unidad,
    this.tipoAcumulacion,
    this.condicion,
    this.condicionSimbolo,
    required this.objetivoAnual,
    this.valorMin,
    this.valorMax,
    this.periodoDe,
    this.periodoHasta,
    required this.puntos,
  });

  final int kpiId;
  final String codigo;
  final String nombre;
  final String? unidad;
  final String? tipoAcumulacion;
  final String? condicion;
  final String? condicionSimbolo;
  final double objetivoAnual;
  final double? valorMin;
  final double? valorMax;
  final String? periodoDe;
  final String? periodoHasta;
  final List<KpiSectorPuntoDiario> puntos;

  bool get isBetween => condicion == 'between';

  factory KpiSectorSerieDiaria.fromJson(Map<String, dynamic> json) {
    final puntos = <KpiSectorPuntoDiario>[];
    final rawPuntos = json['puntos'];
    if (rawPuntos is List) {
      for (final p in rawPuntos) {
        if (p is Map) {
          puntos.add(
            KpiSectorPuntoDiario.fromJson(Map<String, dynamic>.from(p)),
          );
        }
      }
    }
    return KpiSectorSerieDiaria(
      kpiId: _jsonInt(json['kpi_id']) ?? 0,
      codigo: _jsonString(json['codigo']) ?? '',
      nombre: _jsonString(json['nombre']) ?? '',
      unidad: _jsonString(json['unidad']),
      tipoAcumulacion: _jsonString(json['tipo_acumulacion']),
      condicion: _jsonString(json['condicion']),
      condicionSimbolo: _jsonString(json['condicion_simbolo']),
      objetivoAnual: _jsonDouble(json['objetivo_anual']) ?? 0,
      valorMin: _jsonDouble(json['valor_min']),
      valorMax: _jsonDouble(json['valor_max']),
      periodoDe: _jsonString(json['periodo_desde']),
      periodoHasta: _jsonString(json['periodo_hasta']),
      puntos: puntos,
    );
  }
}

class KpisSectorDiaItem {
  const KpisSectorDiaItem({
    required this.kpiId,
    required this.codigo,
    required this.nombre,
    this.unidad,
    this.tipoAcumulacion,
    this.mayorEsMejor = true,
    this.condicion,
    this.condicionSimbolo,
    required this.objetivoAnual,
    this.valorMin,
    this.valorMax,
    required this.tieneResultado,
    this.resultadoDia,
    this.objetivoDia,
    this.resultadoAcumuladoAFecha,
    this.objetivoAcumuladoAFecha,
    required this.progresoDiaPct,
    required this.progresoAcumuladoPct,
    required this.semaforoDia,
    required this.semaforoAcumulado,
  });

  final int kpiId;
  final String codigo;
  final String nombre;
  final String? unidad;
  final String? tipoAcumulacion;
  final bool mayorEsMejor;
  final String? condicion;
  final String? condicionSimbolo;
  final double objetivoAnual;
  final double? valorMin;
  final double? valorMax;
  final bool tieneResultado;
  final double? resultadoDia;
  final double? objetivoDia;
  final double? resultadoAcumuladoAFecha;
  final double? objetivoAcumuladoAFecha;
  final double progresoDiaPct;
  final double progresoAcumuladoPct;
  final String semaforoDia;
  final String semaforoAcumulado;

  bool get isBetween => condicion == 'between';

  factory KpisSectorDiaItem.fromJson(Map<String, dynamic> json) {
    return KpisSectorDiaItem(
      kpiId: _jsonInt(json['kpi_id']) ?? 0,
      codigo: _jsonString(json['codigo']) ?? '',
      nombre: _jsonString(json['nombre']) ?? '',
      unidad: _jsonString(json['unidad']),
      tipoAcumulacion: _jsonString(json['tipo_acumulacion']),
      mayorEsMejor: json['mayor_es_mejor'] != false,
      condicion: _jsonString(json['condicion']),
      condicionSimbolo: _jsonString(json['condicion_simbolo']),
      objetivoAnual: _jsonDouble(json['objetivo_anual']) ?? 0,
      valorMin: _jsonDouble(json['valor_min']),
      valorMax: _jsonDouble(json['valor_max']),
      tieneResultado: _jsonBool(json['tiene_resultado']) ?? false,
      resultadoDia: _jsonDouble(json['resultado_dia']),
      objetivoDia: _jsonDouble(json['objetivo_dia']),
      resultadoAcumuladoAFecha: _jsonDouble(
        json['resultado_acumulado_a_fecha'],
      ),
      objetivoAcumuladoAFecha: _jsonDouble(json['objetivo_acumulado_a_fecha']),
      progresoDiaPct: _jsonDouble(json['progreso_dia_pct']) ?? 0,
      progresoAcumuladoPct: _jsonDouble(json['progreso_acumulado_pct']) ?? 0,
      semaforoDia: _jsonString(json['semaforo_dia']) ?? 'gris',
      semaforoAcumulado: _jsonString(json['semaforo_acumulado']) ?? 'gris',
    );
  }
}

class KpisSectorDiaResponse {
  const KpisSectorDiaResponse({
    required this.fecha,
    required this.sector,
    required this.kpis,
  });

  final String fecha;
  final KpisSectorialSector sector;
  final List<KpisSectorDiaItem> kpis;

  factory KpisSectorDiaResponse.fromJson(Map<String, dynamic> json) {
    final rawSector = json['sector'];
    final sector = rawSector is Map
        ? KpisSectorialSector.fromJson(Map<String, dynamic>.from(rawSector))
        : KpisSectorialSector(id: null, nombre: null);

    final kpis = <KpisSectorDiaItem>[];
    final rawKpis = json['kpis'];
    if (rawKpis is List) {
      for (final item in rawKpis) {
        if (item is Map) {
          kpis.add(KpisSectorDiaItem.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }

    return KpisSectorDiaResponse(
      fecha: _jsonString(json['fecha']) ?? '',
      sector: sector,
      kpis: kpis,
    );
  }
}

// --- Horario esperado models -------------------------------------------------

class HorarioEsperadoBloque {
  const HorarioEsperadoBloque({required this.entrada, required this.salida});

  final String entrada;
  final String salida;

  factory HorarioEsperadoBloque.fromJson(Map<String, dynamic> json) {
    return HorarioEsperadoBloque(
      entrada: _jsonString(json['entrada']) ?? '',
      salida: _jsonString(json['salida']) ?? '',
    );
  }
}

class HorarioEsperadoResponse {
  const HorarioEsperadoResponse({
    required this.tieneExcepcion,
    required this.bloques,
    this.tolerancia,
  });

  final bool tieneExcepcion;
  final List<HorarioEsperadoBloque> bloques;
  final int? tolerancia;

  factory HorarioEsperadoResponse.fromJson(Map<String, dynamic> json) {
    final rawBloques = json['bloques'];
    final bloques = rawBloques is List
        ? rawBloques
              .whereType<Map<String, dynamic>>()
              .map(HorarioEsperadoBloque.fromJson)
              .toList()
        : <HorarioEsperadoBloque>[];
    return HorarioEsperadoResponse(
      tieneExcepcion: json['tiene_excepcion'] == true,
      bloques: bloques,
      tolerancia: _jsonInt(json['tolerancia']),
    );
  }
}

// ─── Premios y concursos — modelos ───────────────────────────────────────────

class SectorPremio {
  const SectorPremio({this.id, this.nombre});

  final int? id;
  final String? nombre;

  factory SectorPremio.fromJson(Map<String, dynamic> json) {
    return SectorPremio(
      id: _jsonInt(json['id']),
      nombre: _jsonString(json['nombre']),
    );
  }
}

class ConcursoPremio {
  const ConcursoPremio({
    required this.id,
    this.codigo,
    this.nombre,
    this.descripcion,
    this.alcance,
    this.sector,
  });

  final int id;
  final String? codigo;
  final String? nombre;
  final String? descripcion;
  final String? alcance;
  final SectorPremio? sector;

  factory ConcursoPremio.fromJson(Map<String, dynamic> json) {
    final rawSector = json['sector'];
    return ConcursoPremio(
      id: _jsonInt(json['id']) ?? 0,
      codigo: _jsonString(json['codigo']),
      nombre: _jsonString(json['nombre']),
      descripcion: _jsonString(json['descripcion']),
      alcance: _jsonString(json['alcance']),
      sector: rawSector is Map<String, dynamic>
          ? SectorPremio.fromJson(rawSector)
          : null,
    );
  }
}

class PremioItem {
  const PremioItem({
    required this.id,
    this.periodo,
    required this.periodoYear,
    required this.periodoMonth,
    this.mesNombre,
    this.ranking,
    this.observaciones,
    this.concurso,
    this.sectorEmpleado,
  });

  final int id;
  final String? periodo;
  final int periodoYear;
  final int periodoMonth;
  final String? mesNombre;
  final int? ranking;
  final String? observaciones;
  final ConcursoPremio? concurso;
  final SectorPremio? sectorEmpleado;

  factory PremioItem.fromJson(Map<String, dynamic> json) {
    final rawConcurso = json['concurso'];
    final rawSector = json['sector_empleado'];
    return PremioItem(
      id: _jsonInt(json['id']) ?? 0,
      periodo: _jsonString(json['periodo']),
      periodoYear: _jsonInt(json['periodo_year']) ?? 0,
      periodoMonth: _jsonInt(json['periodo_month']) ?? 0,
      mesNombre: _jsonString(json['mes_nombre']),
      ranking: _jsonInt(json['ranking']),
      observaciones: _jsonString(json['observaciones']),
      concurso: rawConcurso is Map<String, dynamic>
          ? ConcursoPremio.fromJson(rawConcurso)
          : null,
      sectorEmpleado: rawSector is Map<String, dynamic>
          ? SectorPremio.fromJson(rawSector)
          : null,
    );
  }
}

class PremiosMesItem {
  const PremiosMesItem({required this.mes, this.nombre, required this.premios});

  final int mes;
  final String? nombre;
  final List<PremioItem> premios;

  factory PremiosMesItem.fromJson(Map<String, dynamic> json) {
    final rawPremios = json['premios'];
    final premios = rawPremios is List
        ? rawPremios
              .whereType<Map<String, dynamic>>()
              .map(PremioItem.fromJson)
              .toList()
        : <PremioItem>[];
    return PremiosMesItem(
      mes: _jsonInt(json['mes']) ?? 0,
      nombre: _jsonString(json['nombre']),
      premios: premios,
    );
  }
}

class PremiosResumen {
  const PremiosResumen({
    required this.totalPremios,
    this.mejorRanking,
    required this.primerosPuestos,
    required this.podios,
  });

  final int totalPremios;
  final int? mejorRanking;
  final int primerosPuestos;
  final int podios;

  factory PremiosResumen.fromJson(Map<String, dynamic> json) {
    return PremiosResumen(
      totalPremios: _jsonInt(json['total_premios']) ?? 0,
      mejorRanking: _jsonInt(json['mejor_ranking']),
      primerosPuestos: _jsonInt(json['primeros_puestos']) ?? 0,
      podios: _jsonInt(json['podios']) ?? 0,
    );
  }
}

class PremiosResponse {
  const PremiosResponse({
    required this.anio,
    this.sector,
    required this.resumen,
    required this.meses,
  });

  final int anio;
  final SectorPremio? sector;
  final PremiosResumen resumen;
  final List<PremiosMesItem> meses;

  factory PremiosResponse.fromJson(Map<String, dynamic> json) {
    final rawSector = json['sector'];
    final rawResumen = json['resumen'];
    final rawMeses = json['meses'];
    return PremiosResponse(
      anio: _jsonInt(json['anio']) ?? 0,
      sector: rawSector is Map<String, dynamic>
          ? SectorPremio.fromJson(rawSector)
          : null,
      resumen: rawResumen is Map<String, dynamic>
          ? PremiosResumen.fromJson(rawResumen)
          : const PremiosResumen(
              totalPremios: 0,
              primerosPuestos: 0,
              podios: 0,
            ),
      meses: rawMeses is List
          ? rawMeses
                .whereType<Map<String, dynamic>>()
                .map(PremiosMesItem.fromJson)
                .toList()
          : [],
    );
  }
}

// ─── Trivia Operativa — modelos ──────────────────────────────────────────────

class TriviaInfo {
  const TriviaInfo({
    required this.id,
    required this.titulo,
    this.descripcion,
    this.fechaInicio,
    this.fechaFin,
    required this.estado,
    this.premio,
    this.mensajeGanador,
    this.anio,
  });

  final int id;
  final String titulo;
  final String? descripcion;
  final String? fechaInicio;
  final String? fechaFin;
  final String estado;
  final String? premio;
  final String? mensajeGanador;
  final int? anio;

  factory TriviaInfo.fromJson(Map<String, dynamic> json) {
    return TriviaInfo(
      id: _jsonInt(json['id']) ?? 0,
      titulo: _jsonString(json['titulo']) ?? '',
      descripcion: _jsonString(json['descripcion']),
      fechaInicio: _jsonString(json['fecha_inicio']),
      fechaFin: _jsonString(json['fecha_fin']),
      estado: _jsonString(json['estado']) ?? '',
      premio: _jsonString(json['premio']),
      mensajeGanador: _jsonString(json['mensaje_ganador']),
      anio: _jsonInt(json['anio']),
    );
  }
}

class TriviaParticipacion {
  const TriviaParticipacion({
    required this.estadoResultado,
    this.puntosTotal,
    this.correctas,
    this.incorrectas,
    this.tiempoTotalSegundos,
    this.posicion,
    this.fueraRanking = false,
    required this.esGanador,
  });

  final String estadoResultado;
  final int? puntosTotal;
  final int? correctas;
  final int? incorrectas;
  final int? tiempoTotalSegundos;
  final int? posicion;
  final bool fueraRanking;
  final bool esGanador;

  factory TriviaParticipacion.fromJson(Map<String, dynamic> json) {
    return TriviaParticipacion(
      estadoResultado: _jsonString(json['estado_resultado']) ?? '',
      puntosTotal: _jsonInt(json['puntos_total']),
      correctas: _jsonInt(json['correctas']),
      incorrectas: _jsonInt(json['incorrectas']),
      tiempoTotalSegundos: _jsonInt(json['tiempo_total_segundos']),
      posicion: _jsonInt(json['posicion']),
      fueraRanking: _jsonBool(json['fuera_ranking']) ?? false,
      esGanador: _jsonBool(json['es_ganador']) ?? false,
    );
  }
}

class TriviaEstadoResponse {
  const TriviaEstadoResponse({
    required this.hayTriviaActiva,
    this.trivia,
    required this.yaParticipo,
    this.enProgreso = false,
    this.participacion,
  });

  final bool hayTriviaActiva;
  final TriviaInfo? trivia;
  final bool yaParticipo;
  final bool enProgreso;
  final TriviaParticipacion? participacion;

  factory TriviaEstadoResponse.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    final data = rawData is Map<String, dynamic>
        ? rawData
        : rawData is Map
        ? Map<String, dynamic>.from(rawData)
        : json;
    final rawTrivia = data['trivia'];
    final rawParticipacion = data['participacion'];
    return TriviaEstadoResponse(
      hayTriviaActiva: _jsonBool(data['hay_trivia_activa']) ?? false,
      trivia: rawTrivia is Map
          ? TriviaInfo.fromJson(Map<String, dynamic>.from(rawTrivia))
          : null,
      yaParticipo: _jsonBool(data['ya_participo']) ?? false,
      enProgreso: _jsonBool(data['en_progreso']) ?? false,
      participacion: rawParticipacion is Map
          ? TriviaParticipacion.fromJson(
              Map<String, dynamic>.from(rawParticipacion),
            )
          : null,
    );
  }
}

class TriviaQuestion {
  const TriviaQuestion({
    required this.id,
    required this.texto,
    required this.opcionA,
    required this.opcionB,
    required this.opcionC,
    required this.opcionD,
    this.orden,
    this.puntos,
  });

  final int id;
  final String texto;
  final String opcionA;
  final String opcionB;
  final String opcionC;
  final String opcionD;
  final int? orden;
  final int? puntos;

  factory TriviaQuestion.fromJson(Map<String, dynamic> json) {
    return TriviaQuestion(
      id: _jsonInt(json['id']) ?? 0,
      texto: _jsonString(json['texto']) ?? '',
      opcionA: _jsonString(json['opcion_a']) ?? '',
      opcionB: _jsonString(json['opcion_b']) ?? '',
      opcionC: _jsonString(json['opcion_c']) ?? '',
      opcionD: _jsonString(json['opcion_d']) ?? '',
      orden: _jsonInt(json['orden']),
      puntos: _jsonInt(json['puntos']),
    );
  }
}

class TriviaIniciarResponse {
  const TriviaIniciarResponse({
    required this.triviaId,
    this.titulo,
    required this.preguntas,
    this.enProgreso = false,
  });

  final int triviaId;
  final String? titulo;
  final List<TriviaQuestion> preguntas;
  final bool enProgreso;

  factory TriviaIniciarResponse.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    final data = rawData is Map<String, dynamic>
        ? rawData
        : rawData is Map
        ? Map<String, dynamic>.from(rawData)
        : json;
    final rawPreguntas = data['preguntas'];
    final preguntas = <TriviaQuestion>[];
    if (rawPreguntas is List) {
      for (final p in rawPreguntas) {
        if (p is Map) {
          preguntas.add(TriviaQuestion.fromJson(Map<String, dynamic>.from(p)));
        }
      }
    }
    return TriviaIniciarResponse(
      triviaId: _jsonInt(data['trivia_id']) ?? 0,
      titulo: _jsonString(data['titulo']),
      preguntas: preguntas,
      enProgreso: _jsonBool(json['en_progreso']) ?? false,
    );
  }
}

class TriviaRespuestaEnvio {
  const TriviaRespuestaEnvio({
    required this.preguntaId,
    required this.respuesta,
    this.tiempoRespuestaSegundos,
  });

  final int preguntaId;
  final String respuesta;
  final int? tiempoRespuestaSegundos;

  Map<String, dynamic> toJson() {
    return {
      'pregunta_id': preguntaId,
      'respuesta': respuesta,
      if (tiempoRespuestaSegundos != null)
        'tiempo_respuesta_segundos': tiempoRespuestaSegundos,
    };
  }
}

class TriviaFinalizarResponse {
  const TriviaFinalizarResponse({
    this.puntosTotal,
    this.correctas,
    this.incorrectas,
    this.tiempoTotalSegundos,
    this.posicion,
    this.fueraRanking = false,
    this.siguienteTriviaDisponible,
  });

  final int? puntosTotal;
  final int? correctas;
  final int? incorrectas;
  final int? tiempoTotalSegundos;
  final int? posicion;
  final bool fueraRanking;
  final TriviaSiguiente? siguienteTriviaDisponible;

  factory TriviaFinalizarResponse.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    final data = rawData is Map<String, dynamic>
        ? rawData
        : rawData is Map
        ? Map<String, dynamic>.from(rawData)
        : json;
    final sigRaw = data['siguiente_trivia_disponible'];
    TriviaSiguiente? siguiente;
    if (sigRaw is Map) {
      siguiente = TriviaSiguiente.fromJson(Map<String, dynamic>.from(sigRaw));
    }
    return TriviaFinalizarResponse(
      puntosTotal: _jsonInt(data['puntos_total']),
      correctas: _jsonInt(data['correctas']),
      incorrectas: _jsonInt(data['incorrectas']),
      tiempoTotalSegundos: _jsonInt(data['tiempo_total_segundos']),
      posicion: _jsonInt(data['posicion']),
      fueraRanking: _jsonBool(data['fuera_ranking']) ?? false,
      siguienteTriviaDisponible: siguiente,
    );
  }
}

class TriviaSiguiente {
  const TriviaSiguiente({
    required this.triviaId,
    required this.titulo,
    this.descripcion,
    this.fechaFin,
  });

  final int triviaId;
  final String titulo;
  final String? descripcion;
  final String? fechaFin;

  factory TriviaSiguiente.fromJson(Map<String, dynamic> json) {
    return TriviaSiguiente(
      triviaId: _jsonInt(json['trivia_id']) ?? 0,
      titulo: (json['titulo'] as String?) ?? '',
      descripcion: json['descripcion'] as String?,
      fechaFin: json['fecha_fin'] as String?,
    );
  }
}

class TriviaRankingItem {
  const TriviaRankingItem({
    required this.posicion,
    this.empleadoId,
    this.empleadoNombre,
    this.sector,
    this.puntosTotal,
    this.tiempoTotalSegundos,
    this.fechaInicioParticipacion,
  });

  final int posicion;
  final int? empleadoId;
  final String? empleadoNombre;
  final String? sector;
  final int? puntosTotal;
  final int? tiempoTotalSegundos;
  final String? fechaInicioParticipacion;

  factory TriviaRankingItem.fromJson(Map<String, dynamic> json) {
    return TriviaRankingItem(
      posicion: _jsonInt(json['posicion']) ?? 0,
      empleadoId: _jsonInt(json['empleado_id']),
      empleadoNombre: _jsonString(json['empleado_nombre']),
      sector: _jsonString(json['sector']),
      puntosTotal: _jsonInt(json['puntos_total']),
      tiempoTotalSegundos: _jsonInt(json['tiempo_total_segundos']),
      fechaInicioParticipacion: _jsonString(json['fecha_inicio_participacion']),
    );
  }
}

class TriviaRankingResponse {
  const TriviaRankingResponse({required this.trivia, required this.ranking});

  final TriviaInfo trivia;
  final List<TriviaRankingItem> ranking;

  factory TriviaRankingResponse.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    final data = rawData is Map<String, dynamic>
        ? rawData
        : rawData is Map
        ? Map<String, dynamic>.from(rawData)
        : json;
    final rawTrivia = data['trivia'];
    final rawRanking = data['ranking'];
    final ranking = <TriviaRankingItem>[];
    if (rawRanking is List) {
      for (final r in rawRanking) {
        if (r is Map) {
          ranking.add(TriviaRankingItem.fromJson(Map<String, dynamic>.from(r)));
        }
      }
    }
    return TriviaRankingResponse(
      trivia: rawTrivia is Map
          ? TriviaInfo.fromJson(Map<String, dynamic>.from(rawTrivia))
          : const TriviaInfo(id: 0, titulo: '', estado: ''),
      ranking: ranking,
    );
  }
}

class TriviaHistorialItem {
  const TriviaHistorialItem({
    required this.id,
    this.titulo,
    this.fechaInicio,
    this.fechaFin,
    this.estado,
    this.premio,
    this.ganadorNombre,
    this.ganadorDni,
    this.ganadorPuntos,
  });

  final int id;
  final String? titulo;
  final String? fechaInicio;
  final String? fechaFin;
  final String? estado;
  final String? premio;
  final String? ganadorNombre;
  final String? ganadorDni;
  final int? ganadorPuntos;

  factory TriviaHistorialItem.fromJson(Map<String, dynamic> json) {
    return TriviaHistorialItem(
      id: _jsonInt(json['id']) ?? 0,
      titulo: _jsonString(json['titulo']),
      fechaInicio: _jsonString(json['fecha_inicio']),
      fechaFin: _jsonString(json['fecha_fin']),
      estado: _jsonString(json['estado']),
      premio: _jsonString(json['premio']),
      ganadorNombre: _jsonString(json['ganador_nombre']),
      ganadorDni: _jsonString(json['ganador_dni']),
      ganadorPuntos: _jsonInt(json['ganador_puntos']),
    );
  }
}

class TriviaHistorialResponse {
  const TriviaHistorialResponse({
    required this.items,
    required this.total,
    required this.page,
    required this.perPage,
  });

  final List<TriviaHistorialItem> items;
  final int total;
  final int page;
  final int perPage;

  factory TriviaHistorialResponse.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    final items = <TriviaHistorialItem>[];
    if (rawData is List) {
      for (final item in rawData) {
        if (item is Map) {
          items.add(
            TriviaHistorialItem.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }
    return TriviaHistorialResponse(
      items: items,
      total: _jsonInt(json['total']) ?? items.length,
      page: _jsonInt(json['page']) ?? 1,
      perPage: _jsonInt(json['per_page']) ?? 10,
    );
  }
}

class TriviaMyHistorialItem {
  const TriviaMyHistorialItem({
    required this.triviaId,
    this.titulo,
    this.estadoTrivia,
    this.fechaInicio,
    this.fechaFin,
    this.premio,
    this.puntosTotal,
    this.correctas,
    this.incorrectas,
    this.tiempoTotalSegundos,
    this.posicion,
    this.fueraRanking = false,
    this.esGanador = false,
    this.estadoResultado,
    this.fechaInicioParticipacion,
    this.fechaFinalizacion,
  });

  final int triviaId;
  final String? titulo;
  final String? estadoTrivia;
  final String? fechaInicio;
  final String? fechaFin;
  final String? premio;
  final int? puntosTotal;
  final int? correctas;
  final int? incorrectas;
  final int? tiempoTotalSegundos;
  final int? posicion;
  final bool fueraRanking;
  final bool esGanador;
  final String? estadoResultado;
  final String? fechaInicioParticipacion;
  final String? fechaFinalizacion;

  factory TriviaMyHistorialItem.fromJson(Map<String, dynamic> json) {
    return TriviaMyHistorialItem(
      triviaId: _jsonInt(json['trivia_id']) ?? 0,
      titulo: _jsonString(json['titulo']),
      estadoTrivia: _jsonString(json['estado_trivia']),
      fechaInicio: _jsonString(json['fecha_inicio']),
      fechaFin: _jsonString(json['fecha_fin']),
      premio: _jsonString(json['premio']),
      puntosTotal: _jsonInt(json['puntos_total']),
      correctas: _jsonInt(json['correctas']),
      incorrectas: _jsonInt(json['incorrectas']),
      tiempoTotalSegundos: _jsonInt(json['tiempo_total_segundos']),
      posicion: _jsonInt(json['posicion']),
      fueraRanking: _jsonBool(json['fuera_ranking']) ?? false,
      esGanador: _jsonBool(json['es_ganador']) ?? false,
      estadoResultado: _jsonString(json['estado_resultado']),
      fechaInicioParticipacion: _jsonString(json['fecha_inicio_participacion']),
      fechaFinalizacion: _jsonString(json['fecha_finalizacion']),
    );
  }
}

class TriviaGanadorResponse {
  const TriviaGanadorResponse({
    required this.triviaId,
    this.titulo,
    this.premio,
    this.mensajeGanador,
    this.empleadoId,
    this.empleadoDni,
    this.empleadoNombre,
    this.puntosTotal,
    this.tiempoTotalSegundos,
    this.fechaRegistro,
  });

  final int triviaId;
  final String? titulo;
  final String? premio;
  final String? mensajeGanador;
  final int? empleadoId;
  final String? empleadoDni;
  final String? empleadoNombre;
  final int? puntosTotal;
  final int? tiempoTotalSegundos;
  final String? fechaRegistro;

  factory TriviaGanadorResponse.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    final data = rawData is Map<String, dynamic>
        ? rawData
        : rawData is Map
        ? Map<String, dynamic>.from(rawData)
        : json;
    return TriviaGanadorResponse(
      triviaId: _jsonInt(data['trivia_id']) ?? 0,
      titulo: _jsonString(data['titulo']),
      premio: _jsonString(data['premio']),
      mensajeGanador: _jsonString(data['mensaje_ganador']),
      empleadoId: _jsonInt(data['empleado_id']),
      empleadoDni: _jsonString(data['empleado_dni']),
      empleadoNombre: _jsonString(data['empleado_nombre']),
      puntosTotal: _jsonInt(data['puntos_total']),
      tiempoTotalSegundos: _jsonInt(data['tiempo_total_segundos']),
      fechaRegistro: _jsonString(data['fecha_registro']),
    );
  }
}

class TriviaRankingAnualItem {
  const TriviaRankingAnualItem({
    this.posicion,
    this.empleadoId,
    this.empleadoNombre,
    this.sector,
    this.puntosAnuales,
    this.triviasParticipadas,
    this.triviasGanadas,
    this.correctasTotales,
    this.tiempoTotalAnual,
  });

  final int? posicion;
  final int? empleadoId;
  final String? empleadoNombre;
  final String? sector;
  final int? puntosAnuales;
  final int? triviasParticipadas;
  final int? triviasGanadas;
  final int? correctasTotales;
  final int? tiempoTotalAnual;

  factory TriviaRankingAnualItem.fromJson(Map<String, dynamic> json) {
    return TriviaRankingAnualItem(
      posicion: _jsonInt(json['posicion']),
      empleadoId: _jsonInt(json['empleado_id']),
      empleadoNombre: _jsonString(json['empleado_nombre']),
      sector: _jsonString(json['sector']),
      puntosAnuales: _jsonInt(json['puntos_anuales']),
      triviasParticipadas: _jsonInt(json['trivias_participadas']),
      triviasGanadas: _jsonInt(json['trivias_ganadas']),
      correctasTotales: _jsonInt(json['correctas_totales']),
      tiempoTotalAnual: _jsonInt(json['tiempo_total_anual']),
    );
  }
}

class TriviaRankingAnualResponse {
  const TriviaRankingAnualResponse({required this.anio, required this.items});

  final int anio;
  final List<TriviaRankingAnualItem> items;

  factory TriviaRankingAnualResponse.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    final items = <TriviaRankingAnualItem>[];
    if (rawData is List) {
      for (final item in rawData) {
        if (item is Map) {
          items.add(
            TriviaRankingAnualItem.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    }
    return TriviaRankingAnualResponse(
      anio: _jsonInt(json['anio']) ?? DateTime.now().year,
      items: items,
    );
  }
}

class TriviaGanadorAnualResponse {
  const TriviaGanadorAnualResponse({
    this.anio,
    this.empleadoId,
    this.empleadoNombre,
    this.sector,
    this.puntosAnuales,
    this.triviasParticipadas,
    this.triviasGanadas,
    this.posicion,
  });

  final int? anio;
  final int? empleadoId;
  final String? empleadoNombre;
  final String? sector;
  final int? puntosAnuales;
  final int? triviasParticipadas;
  final int? triviasGanadas;
  final int? posicion;

  factory TriviaGanadorAnualResponse.fromJson(Map<String, dynamic> json) {
    final rawData = json['data'];
    final data = rawData is Map<String, dynamic>
        ? rawData
        : rawData is Map
        ? Map<String, dynamic>.from(rawData)
        : json;
    return TriviaGanadorAnualResponse(
      anio: _jsonInt(data['anio']),
      empleadoId: _jsonInt(data['empleado_id']),
      empleadoNombre: _jsonString(data['empleado_nombre']),
      sector: _jsonString(data['sector']),
      puntosAnuales: _jsonInt(data['puntos_anuales']),
      triviasParticipadas: _jsonInt(data['trivias_participadas']),
      triviasGanadas: _jsonInt(data['trivias_ganadas']),
      posicion: _jsonInt(data['posicion']),
    );
  }
}

class TriviaNotificacion {
  const TriviaNotificacion({
    required this.id,
    this.triviaId,
    this.triviaTitulo,
    this.tipo,
    this.mensaje,
    this.enviadaEn,
    this.fechaFinTrivia,
  });

  final int id;
  final int? triviaId;
  final String? triviaTitulo;
  final String? tipo;
  final String? mensaje;
  final String? enviadaEn;
  final String? fechaFinTrivia;

  factory TriviaNotificacion.fromJson(Map<String, dynamic> json) {
    return TriviaNotificacion(
      id: _jsonInt(json['id']) ?? 0,
      triviaId: _jsonInt(json['trivia_id']),
      triviaTitulo: _jsonString(json['trivia_titulo']),
      tipo: _jsonString(json['tipo']),
      mensaje: _jsonString(json['mensaje']),
      enviadaEn: _jsonString(json['enviada_en']),
      fechaFinTrivia: _jsonString(json['fecha_fin_trivia']),
    );
  }
}

// ─── ApiErrorData (interno) ───────────────────────────────────────────────────

class _ApiErrorData {
  const _ApiErrorData({
    required this.message,
    this.alertaFraude,
    this.eventoId,
    this.distanciaM,
    this.toleranciaM,
    this.code,
    this.cooldownSegundosRestantes,
  });

  final String message;
  final bool? alertaFraude;
  final int? eventoId;
  final double? distanciaM;
  final double? toleranciaM;
  final String? code;
  final int? cooldownSegundosRestantes;
}
