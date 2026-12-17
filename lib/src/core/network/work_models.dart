import 'dart:convert';
import 'dart:typed_data';

List<Map<String, dynamic>> workMaps(dynamic value) => (value as List? ?? [])
    .map((e) => Map<String, dynamic>.from(e as Map))
    .toList();

bool workFlag(dynamic value) => value == true || value == 1;

String workState(dynamic value) =>
    const {
      'pendiente': 'Pendiente',
      'en_curso': 'En curso',
      'pausada': 'En pausa',
      'finalizada': 'Pendiente de revisión',
      'aprobada': 'Aprobada',
      'devuelta': 'Devuelta para rehacer',
      'cancelada': 'Anulada',
    }[value] ??
    'Estado desconocido ($value)';

/// The tuple is the identity: IDs are independent in the two backend modules.
class WorkReference {
  const WorkReference(this.module, this.id);
  final String module;
  final int id;
  String get key => '$module:$id';
  static WorkReference? fromRoute(String route) {
    final match = RegExp(
      r'^/(tareas|vacios)/([1-9][0-9]*)/?$',
    ).firstMatch(route);
    return match == null
        ? null
        : WorkReference(match[1]!, int.parse(match[2]!));
  }
}

/// Immutable command snapshot, persisted before the first network attempt.
class WorkCommand {
  WorkCommand({
    required this.action,
    required Map<String, dynamic> body,
    List<Uint8List> photos = const [],
  }) : body = Map.unmodifiable(body),
       photos = List.unmodifiable(photos.map((p) => Uint8List.fromList(p)));
  final String action;
  final Map<String, dynamic> body;
  final List<Uint8List> photos;
  String encode() => jsonEncode({
    'action': action,
    'body': body,
    'photos': photos.map(base64Encode).toList(),
  });
  factory WorkCommand.decode(String source) {
    final data = jsonDecode(source) as Map;
    return WorkCommand(
      action: data['action'] as String,
      body: Map<String, dynamic>.from(data['body'] as Map),
      photos: (data['photos'] as List)
          .map((p) => base64Decode(p as String))
          .toList(),
    );
  }
}

/// Server values plus a monotonic elapsed duration; never sent back as time.
Map<String, int?> workTimes(Map<String, dynamic> detail, Duration elapsed) {
  final metrics = detail['metricas'] as Map? ?? {};
  final state = detail['estado'];
  final seconds = elapsed.inSeconds;
  int? value(String key, bool advances) {
    final base = metrics[key] as num?;
    return base == null ? null : base.toInt() + (advances ? seconds : 0);
  }

  return {
    'Total': value(
      'segundos_totales',
      state == 'en_curso' || state == 'pausada',
    ),
    'Pausas': value('segundos_pausa', state == 'pausada'),
    'Efectivo': value('segundos_efectivos', state == 'en_curso'),
  };
}
