import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:uuid/uuid.dart';
import '../../core/network/mobile_api_client.dart';
import '../../core/network/work_models.dart';
import '../../core/reuniones/notifications_navigation.dart';

String _errorText(Object error) => error is ApiException
    ? error.message
    : 'No se pudo completar la operación. Revisá la conexión y reintentá.';
String _date(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
String _duration(int? value) => value == null
    ? '—'
    : '${value ~/ 3600}:${(value ~/ 60 % 60).toString().padLeft(2, '0')}:${(value % 60).toString().padLeft(2, '0')}';

class _WorkSchedule extends StatelessWidget {
  const _WorkSchedule(this.data);
  final Map<String, dynamic> data;

  @override
  Widget build(BuildContext context) {
    final hour = RegExp(
      r'^(\d{1,2}:\d{2})',
    ).firstMatch('${data['hora_programada'] ?? ''}')?.group(1)?.padLeft(5, '0');
    final colors = Theme.of(context).colorScheme;
    final late = workFlag(data['atrasada']);
    final color = late ? colors.error : colors.primary;
    return Wrap(
      spacing: 10,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.schedule, size: 16, color: color),
            const SizedBox(width: 4),
            Text(
              hour == null ? 'Sin horario' : '$hour h',
              style: TextStyle(color: color, fontWeight: FontWeight.bold),
            ),
          ],
        ),
        if (late) Text('Atrasada', style: TextStyle(color: color)),
      ],
    );
  }
}

String _displayDate(dynamic value, {bool time = false}) {
  final raw = value?.toString() ?? '';
  final parsed = DateTime.tryParse(raw);
  if (parsed == null) return '—';
  // Work timestamps belong to the server's Argentina timezone, not the device.
  final date = parsed.isUtc
      ? parsed.subtract(const Duration(hours: 3))
      : parsed;
  final day =
      '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  return time
      ? '$day · ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}'
      : day;
}

class _WorkStatus extends StatelessWidget {
  const _WorkStatus(this.state);
  final dynamic state;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = switch (state) {
      'en_curso' || 'aprobada' => colors.primary,
      'cancelada' => colors.error,
      _ => colors.secondary,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        workState(state),
        style: Theme.of(context).textTheme.labelMedium?.copyWith(
          color: color,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

const _closedStates = {'finalizada', 'aprobada', 'cancelada'};

int _pendingOrder(Map<String, dynamic> a, Map<String, dynamic> b) {
  int rank(dynamic state) => switch (state) {
    'en_curso' => 0,
    'pausada' => 1,
    _ => 2,
  };
  final state = rank(a['estado']).compareTo(rank(b['estado']));
  if (state != 0) return state;
  final date = '${a['fecha']}'.compareTo('${b['fecha']}');
  if (date != 0) return date;
  String hour(dynamic value) =>
      value == null || value == '' ? '24:00' : '$value'.padLeft(5, '0');
  final time = hour(a['hora_programada']).compareTo(hour(b['hora_programada']));
  if (time != 0) return time;
  return (a['id'] as num).compareTo(b['id'] as num);
}

(String, Color) _priority(
  Map<String, dynamic> item,
  DateTime now,
  ColorScheme colors,
) {
  final state = item['estado'];
  final dark = colors.brightness == Brightness.dark;
  if (_closedStates.contains(state)) return ('', colors.onSurfaceVariant);
  if (state == 'en_curso') {
    return ('', dark ? Colors.greenAccent : Colors.green.shade800);
  }
  if (state == 'pausada') {
    return ('', dark ? Colors.purpleAccent.shade100 : Colors.purple.shade800);
  }
  final date = DateTime.tryParse('${item['fecha']}T00:00:00Z');
  if (date == null) return ('', colors.primary);
  final time = item['hora_programada'];
  final due = time == null
      ? null
      : DateTime.tryParse('${item['fecha']} ${time}Z');
  final today = DateTime.utc(now.year, now.month, now.day);
  if (date.isBefore(today) ||
      (due != null && due.isBefore(now)) ||
      workFlag(item['atrasada'])) {
    return ('Vencida', colors.error);
  }
  if (date.isAfter(today)) return ('Futura', colors.onSurfaceVariant);
  if (due != null) {
    final left = due.difference(now);
    if (left <= const Duration(minutes: 30)) {
      return ('Urgente', dark ? Colors.orangeAccent : Colors.orange.shade900);
    }
    if (left <= const Duration(hours: 2)) {
      return ('Próxima', dark ? Colors.yellow : Colors.brown.shade700);
    }
  }
  return ('Hoy', colors.primary);
}

class _AssignmentCard extends StatelessWidget {
  final DateTime now;
  const _AssignmentCard({
    super.key,
    required this.now,
    required this.item,
    required this.onTap,
  });

  final Map<String, dynamic> item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isTask = item['modulo'] == 'tareas';
    final (priority, accent) = _priority(item, now, colors);
    final late = priority == 'Vencida';
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: late ? accent.withValues(alpha: .5) : colors.outlineVariant,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            color: accent.withValues(alpha: .055),
            border: Border(left: BorderSide(color: accent, width: 4)),
          ),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      '${item['titulo'] ?? 'Asignación'}',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Icon(Icons.chevron_right, color: colors.onSurfaceVariant),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (isTask)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: .1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: _WorkSchedule({...item, 'atrasada': false}),
                    ),
                  Text(
                    _displayDate(item['fecha']),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _WorkStatus(item['estado']),
                  if (priority.isNotEmpty)
                    Text(
                      priority,
                      style: TextStyle(
                        color: accent,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  Text(
                    'Asignación #${item['id']}',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Productivity extends StatelessWidget {
  const _Productivity(this.kpi);
  final Map kpi;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final (label, color) = switch (kpi['estado']) {
      'verde' => (
        'Objetivo alcanzado',
        dark ? Colors.greenAccent : Colors.green.shade800,
      ),
      'amarillo' => (
        'Cerca del objetivo',
        dark ? Colors.yellow : Colors.amber.shade900,
      ),
      'rojo' => ('Por debajo del objetivo', theme.colorScheme.error),
      'sin_objetivo' => ('Sin objetivo', theme.colorScheme.onSurfaceVariant),
      _ => ('Sin datos', theme.colorScheme.onSurfaceVariant),
    };
    final angle = kpi['angulo'];
    final maximum = kpi['escala_max'];
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Productividad', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              label,
              style: TextStyle(color: color, fontWeight: FontWeight.bold),
            ),
            if (kpi['valor'] is num) Text("${kpi['valor']} pallets/h"),
            if (kpi['objetivo'] is num)
              Text("Objetivo: ${kpi['objetivo']} pallets/h"),
            if (kpi['porcentaje'] is num)
              Text("Cumplimiento: ${kpi['porcentaje']} %"),
            if (angle is num && maximum is num && maximum > 0) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: (angle / 180).clamp(0.0, 1.0),
                color: color,
                semanticsLabel: 'Posición en la escala de productividad',
              ),
              Text(
                'Escala de 0 a $maximum pallets/h',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _WorkTimes extends StatelessWidget {
  const _WorkTimes(this.times);
  final Map<String, int?> times;
  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Text(
            'Tiempo efectivo',
            style: Theme.of(context).textTheme.labelLarge,
          ),
          const SizedBox(height: 4),
          Text(
            _duration(times['Efectivo']),
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
          const Divider(height: 24),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final name in ['Total', 'Pausas'])
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        name,
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _duration(times[name]),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _WorkEmpty extends StatelessWidget {
  const _WorkEmpty(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class _WorkFormShell extends StatelessWidget {
  const _WorkFormShell({
    required this.title,
    required this.content,
    required this.actions,
    required this.expanded,
  });
  final String title;
  final Widget content;
  final List<Widget> actions;
  final bool expanded;
  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    if (expanded && (size.width < 600 || size.height < 500)) {
      return Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: false,
            title: Text(title, style: Theme.of(context).textTheme.titleLarge),
          ),
          body: SafeArea(
            top: false,
            child: Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                    child: SizedBox(width: double.infinity, child: content),
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: OverflowBar(
                    alignment: MainAxisAlignment.end,
                    spacing: 12,
                    overflowSpacing: 8,
                    children: actions,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      title: Text(title),
      scrollable: true,
      content: content,
      actions: actions,
    );
  }
}

class _WorkActions extends StatelessWidget {
  const _WorkActions({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final single =
          constraints.maxWidth < 300 ||
          MediaQuery.textScalerOf(context).scale(16) > 23;
      return Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (var i = 0; i < children.length; i++)
            SizedBox(
              width:
                  single || (children.length.isOdd && i == children.length - 1)
                  ? constraints.maxWidth
                  : (constraints.maxWidth - 10) / 2,
              child: children[i],
            ),
        ],
      );
    },
  );
}

class MisTareasPage extends StatefulWidget {
  const MisTareasPage({
    super.key,
    required this.api,
    required this.token,
    this.initial,
    this.initialModule = 'tareas',
    this.onOpenCargas,
    this.cargaAccess,
  });
  final MobileApiClient api;
  final String token;
  final WorkReference? initial;
  final String initialModule;
  final Future<void> Function()? onOpenCargas;
  final ValueNotifier<bool>? cargaAccess;
  @override
  State<MisTareasPage> createState() => _MisTareasPageState();
}

class _MisTareasPageState extends State<MisTareasPage>
    with WidgetsBindingObserver {
  List<Map<String, dynamic>> _items = [];
  Map<String, dynamic>? _active;
  String _module = 'tareas';
  bool _history = false;
  String? _status;
  Map _counts = {};
  Timer? _minute;
  bool _foreground = true;
  Duration _offset = const Duration(hours: -3);

  void _switch({String? module, bool history = false, String? status}) {
    setState(() {
      _module = module ?? _module;
      _history = history;
      _status = status;
      _items = [];
      _counts = {};
      _total = 0;
      _active = null;
    });
    _load();
  }

  String? _error;
  DateTimeRange? _range;
  int _page = 1, _total = 0;
  bool _loading = false;
  int _generation = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NotificationsNavigation.refresh.addListener(_refresh);
    _minute = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!mounted || !_foreground || _loading || _history) return;
      if (_loadedDay != null && _loadedDay != _date(_serverNow)) {
        _refresh();
      } else {
        setState(() {});
      }
    });
    _module = widget.initial?.module ?? widget.initialModule;
    _load();
    if (widget.initial != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _open(widget.initial!),
      );
    }
  }

  @override
  void dispose() {
    _minute?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    NotificationsNavigation.refresh.removeListener(_refresh);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) _refresh();
  }

  String? _loadedDay;
  DateTime get _serverNow => DateTime.now().toUtc().add(_offset);
  void _refresh() => unawaited(_load());
  Future<void> _load({bool more = false}) async {
    if (more && _loading) return;
    final generation = ++_generation;
    final page = more ? _page + 1 : 1;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.api.getWork(
        token: widget.token,
        module: 'tareas',
        path: '/bandeja',
        query: {
          'page': '$page',
          'modulo': _module,
          'vista': _history ? 'historial' : 'pendientes',
          if (_status != null) 'estado': _status!,
          if (_range != null) 'desde': _date(_range!.start),
          if (_range != null) 'hasta': _date(_range!.end),
        },
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _counts = data['conteos'] is Map ? data['conteos'] : {};
        final server = DateTime.tryParse('${data['fecha_servidor']}');
        if (server != null) {
          _offset = server
              .toUtc()
              .subtract(const Duration(hours: 3))
              .difference(DateTime.now().toUtc());
        }
        _loadedDay = _date(_serverNow);
        final items = <(String, int), Map<String, dynamic>>{};
        for (final item in [if (more) ..._items, ...workMaps(data['items'])]) {
          items[(item['modulo'] as String, item['id'] as int)] = item;
        }
        _items = items.values.toList();
        _active = data['activa'] is Map
            ? Map<String, dynamic>.from(data['activa'])
            : null;
        _page = page;
        _total = (data['total'] as num?)?.toInt() ?? _items.length;
      });
    } catch (e) {
      if (mounted && generation == _generation) {
        setState(() => _error = _errorText(e));
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _open(WorkReference ref) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => WorkDetailPage(
          api: widget.api,
          token: widget.token,
          reference: ref,
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _filter() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 5),
      initialDateRange: _range,
    );
    if (!mounted || range == null) return;
    if (range.end.difference(range.start).inDays > 366) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Elegí un rango de hasta 366 días.')),
      );
      return;
    }
    setState(() => _range = range);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final now = _serverNow;
    final rows = _items
        .where(
          (item) =>
              item['modulo'] == _module &&
              _closedStates.contains(item['estado']) == _history &&
              (_status == null || item['estado'] == _status),
        )
        .toList();
    if (!_history) rows.sort(_pendingOrder);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mis tareas'),
        actions: [
          IconButton(
            onPressed: _loading ? null : _filter,
            icon: const Icon(Icons.date_range),
            tooltip: 'Filtrar fechas',
          ),
          IconButton(
            onPressed: _loading ? null : _refresh,
            icon: const Icon(Icons.refresh),
            tooltip: 'Actualizar',
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              padding: const EdgeInsets.all(16),
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                if (widget.cargaAccess != null && widget.onOpenCargas != null)
                  ValueListenableBuilder<bool>(
                    valueListenable: widget.cargaAccess!,
                    builder: (_, allowed, _) => allowed
                        ? Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: FilledButton.tonalIcon(
                              icon: const Icon(Icons.local_shipping_rounded),
                              label: const Text('Validación de cargas'),
                              onPressed: widget.onOpenCargas,
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('Mis tareas'),
                      selected: _module == 'tareas',
                      onSelected: (_) => _switch(module: 'tareas'),
                    ),
                    ChoiceChip(
                      label: const Text('Clasificación de vacíos'),
                      selected: _module == 'vacios',
                      onSelected: (_) => _switch(module: 'vacios'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    for (final entry in const {
                      'pendientes': 'Pendientes',
                      'historial': 'Historial',
                    }.entries)
                      ChoiceChip(
                        label: Text(
                          _counts[entry.key] == null
                              ? entry.value
                              : '${entry.value} (${_counts[entry.key]})',
                        ),
                        selected: _history == (entry.key == 'historial'),
                        onSelected: (_) =>
                            _switch(history: entry.key == 'historial'),
                      ),
                  ],
                ),
                if (_history)
                  DropdownButton<String>(
                    isExpanded: true,
                    value: _status ?? '',
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('Todos los estados'),
                      ),
                      for (final state in _closedStates)
                        DropdownMenuItem(
                          value: state,
                          child: Text(workState(state)),
                        ),
                    ],
                    onChanged: (value) => _switch(
                      history: true,
                      status: value == '' ? null : value,
                    ),
                  ),
                const SizedBox(height: 12),
                if (_range != null)
                  ActionChip(
                    label: Text(
                      '${_displayDate(_date(_range!.start))} a ${_displayDate(_date(_range!.end))} · Quitar filtro',
                    ),
                    onPressed: () {
                      setState(() => _range = null);
                      _load();
                    },
                  ),
                if (!_history && _active != null)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.timer_outlined),
                      title: const Text('Retomar actividad'),
                      subtitle: Text(
                        '${_active!['modulo'] == 'vacios' ? 'Clasificación de vacíos' : 'Mis tareas'} #${_active!['id']}',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _open(
                        WorkReference(
                          '${_active!['modulo']}',
                          (_active!['id'] as num).toInt(),
                        ),
                      ),
                    ),
                  ),
                if (_loading) const LinearProgressIndicator(),
                if (_error != null) _WorkError(_error!, retry: _refresh),
                if (!_loading && _error == null && rows.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _total == 0 && _range == null
                          ? 'Todavía no tenés asignaciones en esta sección.'
                          : 'No hay asignaciones de esta sección en las páginas consultadas. Podés cargar más o cambiar las fechas.',
                    ),
                  ),
                for (final item in rows)
                  _AssignmentCard(
                    now: now,
                    key: ValueKey('${item['modulo']}:${item['id']}'),
                    item: item,
                    onTap: () => _open(
                      WorkReference(
                        '${item['modulo']}',
                        (item['id'] as num).toInt(),
                      ),
                    ),
                  ),
                if (_page * 30 < _total)
                  TextButton(
                    onPressed: _loading ? null : () => _load(more: true),
                    child: const Text('Cargar más'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class WorkDetailPage extends StatefulWidget {
  const WorkDetailPage({
    super.key,
    required this.api,
    required this.token,
    required this.reference,
    this.imagePicker,
  });
  final MobileApiClient api;
  final String token;
  final WorkReference reference;
  final ImagePicker? imagePicker;
  @override
  State<WorkDetailPage> createState() => _WorkDetailPageState();
}

class _WorkDetailPageState extends State<WorkDetailPage>
    with WidgetsBindingObserver {
  final _clock = Stopwatch();
  final _storage = const FlutterSecureStorage();
  Timer? _ticker, _poll;
  Map<String, dynamic>? _detail, _config;
  WorkCommand? _pending;
  String? _error;
  bool _loading = false,
      _sending = false,
      _restored = false,
      _foreground = true;
  bool _otherActive = false;
  bool _fetching = false;
  int _loadEpoch = 0;
  bool get _vacios => widget.reference.module == 'vacios';
  String get _path => '/asignaciones/${widget.reference.id}';
  String get _storageKey =>
      'work_command_${sha256.convert(utf8.encode('${widget.api.baseUrl}:${widget.api.mobileApiPrefix}:${_detail?['empresa_id']}:${_detail?['empleado_id']}:${widget.reference.key}'))}';
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NotificationsNavigation.refresh.addListener(_refresh);
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && _foreground && _detail != null) setState(() {});
    });
    _poll = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_foreground && _pending == null) unawaited(_load(background: true));
    });
    _load();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _poll?.cancel();
    _clock.stop();
    WidgetsBinding.instance.removeObserver(this);
    NotificationsNavigation.refresh.removeListener(_refresh);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) _refresh();
  }

  void _refresh() {
    if (!_sending && !_loading) unawaited(_load());
  }

  void _replace(Map<String, dynamic> value) {
    _detail = value;
    _clock
      ..reset()
      ..start();
  }

  Future<void> _load({bool background = false}) async {
    if (_fetching || _sending) return;
    final epoch = ++_loadEpoch;
    _fetching = true;
    setState(() => _loading = !background);
    try {
      final checkActivity =
          !background || ['pendiente', 'devuelta'].contains(_detail?['estado']);
      final values = await Future.wait<Map<String, dynamic>>([
        background && _config != null
            ? Future.value(_config!)
            : widget.api.getWork(
                token: widget.token,
                module: widget.reference.module,
              ),
        widget.api.getWork(
          token: widget.token,
          module: widget.reference.module,
          path: _path,
        ),
        if (checkActivity)
          widget.api.getWork(
            token: widget.token,
            module: 'tareas',
            path: '/bandeja',
          ),
      ]);
      if (!mounted || epoch != _loadEpoch) return;
      final config = values[0];
      final detail = values[1];
      if (checkActivity) {
        final active = values[2]['activa'] as Map?;
        _otherActive =
            active != null &&
            (active['modulo'] != widget.reference.module ||
                active['id'] != widget.reference.id);
      }
      // Restore commands only after the server authorizes this assignment.
      _replace(detail);
      if (!_restored) {
        final saved = await _storage.read(key: _storageKey);
        if (saved != null) _pending = WorkCommand.decode(saved);
        _restored = true;
      }
      if (!mounted || epoch != _loadEpoch) return;
      setState(() {
        _config = config;
        _replace(detail);
        _error = null;
      });
    } catch (e) {
      if (mounted && epoch == _loadEpoch) {
        setState(() => _error = _errorText(e));
      }
    } finally {
      if (mounted && epoch == _loadEpoch) {
        _fetching = false;
        setState(() => _loading = false);
      }
    }
    if (mounted &&
        epoch == _loadEpoch &&
        !_vacios &&
        _detail != null &&
        _detail!['visto_at'] == null &&
        _pending == null &&
        _error == null &&
        [
          'pendiente',
          'en_curso',
          'pausada',
          'devuelta',
        ].contains(_detail!['estado'])) {
      await _execute(WorkCommand(action: 'ver', body: _body({})));
    }
  }

  Map<String, dynamic> _body(Map<String, dynamic> data) => {
    'envio_id': const Uuid().v4(),
    'revision': _detail!['revision'],
    ...data,
  };
  Future<void> _execute(WorkCommand command) async {
    if (_sending) return;
    if (command.action == 'finalizar' &&
        _detail?['estado'] == 'pausada' &&
        _pending == null) {
      setState(() => _error = 'Reanudá la tarea antes de finalizar.');
      return;
    }
    _loadEpoch++;
    _fetching = false;
    setState(() {
      _loading = false;
      _sending = true;
      _pending = command;
      _error = null;
    });
    bool conflict = false;
    try {
      await _storage.write(key: _storageKey, value: command.encode());
      final response = await widget.api.executeWork(
        token: widget.token,
        module: widget.reference.module,
        id: widget.reference.id,
        action: command.action,
        body: command.body,
        photos: command.photos,
      );
      await _storage.delete(key: _storageKey);
      if (!mounted) return;
      setState(() {
        _pending = null;
        _replace(Map<String, dynamic>.from(response['asignacion'] as Map));
      });
    } on ApiException catch (e) {
      conflict = e.statusCode == 409;
      if ([400, 403, 404, 409, 413].contains(e.statusCode)) {
        await _storage.delete(key: _storageKey);
        _pending = null;
      }
      if (mounted) setState(() => _error = _errorText(e));
    } catch (e) {
      if (mounted) setState(() => _error = _errorText(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
    if (conflict && mounted) {
      await _load();
      if (mounted) {
        setState(
          () => _error =
              'La asignación cambió. Revisá el estado actualizado antes de confirmar una nueva acción.',
        );
      }
    }
  }

  Future<void> _action(String action) async {
    if (_sending || _loading || _pending != null) return;
    if (action == 'finalizar' && _detail?['estado'] == 'pausada') return;
    // Polling cannot silently authorize a form against a newer revision.
    final revision = _detail!['revision'];
    final command = await showDialog<WorkCommand>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _WorkActionDialog(
        action: action,
        vacios: _vacios,
        detail: _detail!,
        config: _config!,
        imagePicker: widget.imagePicker,
        makeBody: (data) => {
          'envio_id': const Uuid().v4(),
          'revision': revision,
          ...data,
        },
        onSend:
            [
              'reportar',
              'evidencia',
              'finalizar',
              'cambiar_tipo',
              'no_realizar',
            ].contains(action)
            ? (command) async {
                await _execute(command);
                return _WorkSendResult(
                  error: _error,
                  pending: _pending,
                  detail: _detail!,
                );
              }
            : null,
      ),
    );
    if (command != null && mounted) await _execute(command);
  }

  bool get _canStart {
    final date = _detail?['fecha']?.toString();
    final server = _detail?['fecha_servidor']?.toString();
    return !_otherActive &&
        date != null &&
        server != null &&
        server.length >= 10 &&
        date.compareTo(server.substring(0, 10)) <= 0;
  }

  @override
  Widget build(BuildContext context) {
    final d = _detail;
    final state = d?['estado'];
    final running = state == 'en_curso' || state == 'pausada';
    final ready = state == 'pendiente' || (!_vacios && state == 'devuelta');
    final enabled =
        !_sending && !_loading && _pending == null && _error == null;
    final times = d == null ? <String, int?>{} : workTimes(d, _clock.elapsed);
    final actionButtons = _WorkActions(
      children: [
        if (ready)
          FilledButton(
            onPressed: enabled && _canStart ? () => _action('iniciar') : null,
            child: const Text('Iniciar'),
          ),
        if (state == 'en_curso')
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              backgroundColor: const Color(0xFFFFC107),
              foregroundColor: const Color(0xFF211A00),
            ),
            onPressed: enabled ? () => _action('pausar') : null,
            child: const Text('Pausar'),
          ),
        if (state == 'pausada')
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF2E7D32),
              foregroundColor: Colors.white,
            ),
            onPressed: enabled ? () => _action('reanudar') : null,
            child: const Text('Reanudar'),
          ),
        if (_vacios && running && d?['modo_registro'] == 'tramos')
          OutlinedButton(
            onPressed: enabled && state == 'en_curso'
                ? () => _action('cambiar_tipo')
                : null,
            child: const Text('Cambiar tipo / nuevo lote'),
          ),
        if (running)
          FilledButton(
            onPressed: enabled && state == 'en_curso'
                ? () => _action('finalizar')
                : null,
            child: const Text('Finalizar'),
          ),
        if (running || (_vacios && state == 'finalizada'))
          OutlinedButton(
            onPressed: enabled
                ? () => _action(_vacios ? 'reportar' : 'evidencia')
                : null,
            child: Text(_vacios ? 'Agregar reporte' : 'Agregar evidencia'),
          ),
        if (!_vacios && (ready || running))
          TextButton(
            onPressed: enabled ? () => _action('no_realizar') : null,
            child: const Text('No realizada'),
          ),
      ],
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _vacios ? 'Clasificar vacíos' : 'Detalle de tarea',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        actions: [
          IconButton(
            onPressed: _sending || _loading ? null : _refresh,
            icon: const Icon(Icons.refresh),
            tooltip: 'Actualizar',
          ),
        ],
      ),
      bottomNavigationBar:
          d != null && (ready || running || (_vacios && state == 'finalizada'))
          ? SafeArea(
              top: false,
              minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Align(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 900),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (state == 'pausada')
                        const Padding(
                          padding: EdgeInsets.only(bottom: 8),
                          child: Text('Reanudá la tarea para poder finalizar.'),
                        ),
                      actionButtons,
                    ],
                  ),
                ),
              ),
            )
          : null,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (_loading || _sending) const LinearProgressIndicator(),
              if (_error != null)
                _WorkError(_error!, retry: _sending ? null : _refresh),
              if (_pending != null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Hay un envío pendiente de confirmar. Sus datos y fotos se conservaron. Reintentá el mismo envío para conocer el resultado.',
                        ),
                        TextButton(
                          onPressed: _sending
                              ? null
                              : () => _execute(_pending!),
                          child: const Text('Reintentar envío'),
                        ),
                      ],
                    ),
                  ),
                ),
              if (d != null) ...[
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: DefaultTextStyle.merge(
                      style: Theme.of(context).textTheme.bodyMedium,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${d['tarea_nombre'] ?? 'Clasificación de vacíos'} · #${d['id']}',
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _WorkStatus(state),
                              Text(_displayDate(d['fecha'])),
                              if (!_vacios) _WorkSchedule(d),
                            ],
                          ),
                          const SizedBox(height: 12),
                          if (_closedStates.contains(state)) ...[
                            if (d['inicio'] != null)
                              Text(
                                'Inicio: ${_displayDate(d['inicio'], time: true)}',
                              ),
                            if (d['fin'] != null)
                              Text(
                                'Fin: ${_displayDate(d['fin'], time: true)}',
                              ),
                            if (_vacios && d['cajones_reales'] is num)
                              Text(
                                'Realizado: ${d['cajones_reales'] ~/ 50} pallets y ${d['cajones_reales'] % 50} cajones adicionales',
                              ),
                            if (_vacios &&
                                d['kpi_productividad'] is! Map &&
                                d['metricas']?['pallets_hora'] != null)
                              Text(
                                'Productividad: ${d['metricas']['pallets_hora']} pallets/h',
                              ),
                          ],
                          if (d['empleado_nombre'] != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Text(
                                '${d['empleado_nombre']}',
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            ),
                          if (!_vacios) ...[
                            Text(
                              'Prioridad: ${d['prioridad'] ?? '—'} · Lugar: ${d['lugar'] ?? '—'}',
                            ),
                            if (d['instrucciones'] != null)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                child: Text('${d['instrucciones']}'),
                              ),
                            if (d['unidad'] != null)
                              Text(
                                'Objetivo: ${d['cantidad'] ?? '—'} ${d['unidad']} · Real: ${d['cantidad_real'] ?? '—'}',
                              ),
                            Text(
                              'Intento: ${d['intento'] ?? 1}${workFlag(d['foto_requerida']) ? ' · Foto requerida para completar' : ''}',
                            ),
                          ] else ...[
                            Text(
                              'Objetivo: ${d['cantidad_asignada'] ?? d['pallets_asignados']} ${d['unidad_asignacion'] ?? 'pallets'}',
                            ),
                            if (d['modo_registro'] != 'tramos')
                              Text(
                                'Tipo: ${d['tipo'] ?? 'Tipo pendiente de informar'}',
                              ),
                            if (d['modo_registro'] == 'tramos') ...[
                              const Text('Clasificación por lotes'),
                              for (final s in workMaps(d['tramos']))
                                Text(
                                  'Lote #${s['id']} · ${s['tipo']} · ${s['fin'] == null
                                      ? 'Actual · cantidad al cerrar'
                                      : s['cajones_reales'] == null
                                      ? 'Cantidad sin confirmar'
                                      : '${s['cajones_reales']} cajones'}',
                                ),
                            ],
                            const SizedBox(height: 4),
                            Text(
                              'Litro retornable · 50 cajones por pallet',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            if (d['cajones_reales'] != null)
                              Text(
                                'Producción: ${d['cajones_reales']} cajones · ${(d['cajones_reales'] as num) / 50} pallets',
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (d['revision_nota'] != null)
                  Text('Devolución: ${d['revision_nota']}'),
                if (state == 'cancelada')
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'Anulada: ${d['motivo_anulacion'] ?? 'Sin motivo registrado'}\n${_displayDate(d['anulada_at'], time: true)}',
                      ),
                    ),
                  ),
                if (d['resultado'] != null)
                  Text('Resultado: ${d['resultado']}'),
                if (d['observacion_cierre'] != null)
                  Text('Cierre: ${d['observacion_cierre']}'),
                const SizedBox(height: 16),
                _WorkTimes(times),
                if (_vacios && d['kpi_productividad'] is Map)
                  _Productivity(d['kpi_productividad']),
                const SizedBox(height: 12),
                if (ready && !_canStart)
                  Text(
                    _otherActive
                        ? 'Finalizá la actividad en curso o en pausa antes de iniciar otra.'
                        : 'Podés iniciar a partir de la fecha asignada.',
                  ),
                const SizedBox(height: 24),
                Text('Pausas', style: Theme.of(context).textTheme.titleMedium),
                if (workMaps(d['pausas']).isEmpty)
                  const _WorkEmpty('Todavía no registraste pausas.'),
                for (final pause in workMaps(d['pausas']))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${pause['motivo_nombre']}'),
                    subtitle: Text(
                      '${_displayDate(pause['inicio'], time: true)}\n${pause['fin'] == null ? 'En pausa' : 'Hasta ${_displayDate(pause['fin'], time: true)}'}${'${pause['observacion'] ?? ''}'.isEmpty ? '' : '\n${pause['observacion']}'}${pause['intento'] == null ? '' : '\nIntento ${pause['intento']}'}',
                    ),
                  ),
                const SizedBox(height: 16),
                Text(
                  _vacios ? 'Reportes' : 'Evidencias',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (workMaps(d[_vacios ? 'reportes' : 'evidencias']).isEmpty)
                  _WorkEmpty(
                    _vacios
                        ? 'Sin reportes por el momento.'
                        : 'Todavía no adjuntaste evidencias.',
                  ),
                for (final entry in workMaps(
                  d[_vacios ? 'reportes' : 'evidencias'],
                ))
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${entry['descripcion'] ?? entry['observacion'] ?? ''}',
                          ),
                          if (_vacios)
                            Text(
                              '${entry['tipo']} · ${entry['estado'] ?? ''}\nOrigen: ${[entry['camion'], entry['cliente'], entry['referencia']].where((e) => e != null && '$e'.isNotEmpty).join(' · ').isEmpty ? 'Sin identificar' : [entry['camion'], entry['cliente'], entry['referencia']].where((e) => e != null && '$e'.isNotEmpty).join(' · ')}',
                            ),
                          if (entry['cantidad'] != null)
                            Text('${entry['cantidad']} ${entry['unidad']}'),
                          if (entry['resolucion'] != null)
                            Text('Resolución: ${entry['resolucion']}'),
                          if (entry['intento'] != null)
                            Text('Intento ${entry['intento']}'),
                          if (entry['creado_at'] != null)
                            Text(
                              _displayDate(entry['creado_at'], time: true),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          Wrap(
                            spacing: 8,
                            children: [
                              for (final photo in workMaps(entry['fotos']))
                                _WorkPhoto(
                                  key: ValueKey(
                                    '${widget.reference.module}:${photo['id']}',
                                  ),
                                  api: widget.api,
                                  token: widget.token,
                                  module: widget.reference.module,
                                  id: (photo['id'] as num).toInt(),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _WorkError extends StatelessWidget {
  const _WorkError(this.message, {this.retry});
  final String message;
  final VoidCallback? retry;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(message),
        if (retry != null)
          TextButton(onPressed: retry, child: const Text('Actualizar')),
      ],
    ),
  );
}

class _WorkPhoto extends StatefulWidget {
  const _WorkPhoto({
    super.key,
    required this.api,
    required this.token,
    required this.module,
    required this.id,
  });
  final MobileApiClient api;
  final String token, module;
  final int id;
  @override
  State<_WorkPhoto> createState() => _WorkPhotoState();
}

class _WorkPhotoState extends State<_WorkPhoto> {
  late Future<Uint8List> _bytes = _load();
  Future<Uint8List> _load() => widget.api.getWorkPhoto(
    token: widget.token,
    module: widget.module,
    id: widget.id,
  );
  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: _bytes,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return TextButton(
          onPressed: () => setState(() => _bytes = _load()),
          child: const Text('Reintentar foto'),
        );
      }
      if (!snapshot.hasData) {
        return const SizedBox(
          width: 100,
          height: 100,
          child: Center(child: CircularProgressIndicator()),
        );
      }
      return InkWell(
        onTap: () => showDialog<void>(
          context: context,
          builder: (context) => Dialog(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: InteractiveViewer(child: Image.memory(snapshot.data!)),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cerrar'),
                ),
              ],
            ),
          ),
        ),
        child: Image.memory(
          snapshot.data!,
          width: 110,
          height: 110,
          fit: BoxFit.cover,
        ),
      );
    },
  );
}

class _WorkSendResult {
  const _WorkSendResult({
    required this.error,
    required this.pending,
    required this.detail,
  });
  final String? error;
  final WorkCommand? pending;
  final Map<String, dynamic> detail;
}

class _WorkActionDialog extends StatefulWidget {
  const _WorkActionDialog({
    required this.action,
    required this.vacios,
    required this.detail,
    required this.config,
    required this.makeBody,
    this.onSend,
    this.imagePicker,
  });
  final String action;
  final bool vacios;
  final Map<String, dynamic> detail, config;
  final Map<String, dynamic> Function(Map<String, dynamic>) makeBody;
  final Future<_WorkSendResult> Function(WorkCommand)? onSend;
  final ImagePicker? imagePicker;
  @override
  State<_WorkActionDialog> createState() => _WorkActionDialogState();
}

class _WorkActionDialogState extends State<_WorkActionDialog> {
  final _form = GlobalKey<FormState>();
  final _observation = TextEditingController(),
      _segmentObservation = TextEditingController(),
      _quantity = TextEditingController(),
      _extra = TextEditingController(text: '0'),
      _truck = TextEditingController(),
      _client = TextEditingController(),
      _reference = TextEditingController();
  final List<Uint8List> _photos = [];
  String? _type;
  String _result = 'completa', _report = 'observacion', _unit = 'envases';
  String _productionUnit = 'pallets';
  int get _productionBoxes =>
      (int.tryParse(_quantity.text) ?? 0) *
          (_productionUnit == 'cajones' ? 1 : 50) +
      (_productionUnit == 'cajones' ? 0 : int.tryParse(_extra.text) ?? 0);
  int? _reason;
  int? _segment;
  bool _sendingAction = false;
  WorkCommand? _retryCommand;
  late Map<String, dynamic> _currentDetail = widget.detail;
  bool get _usesSegments => _currentDetail['modo_registro'] == 'tramos';
  bool get _assignedType =>
      _currentDetail['modo_registro'] == 'por_tipo' ||
      workFlag(_currentDetail['tipo_fijado']);
  bool get _changing => widget.action == 'cambiar_tipo';
  bool get _segmentProduction =>
      widget.vacios && _usesSegments && (_closing || _changing);
  Map<String, dynamic>? get _activeSegment => _segments
      .where((s) => s['id'] == _currentDetail['tramo_activo_id'])
      .firstOrNull;
  Map<String, int> get _breakdown {
    final totals = {'propios': 0, 'competencia': 0, 'mixtos': 0};
    for (final s in _segments) {
      final type = s['tipo'];
      if (totals.containsKey(type)) {
        totals[type] =
            totals[type]! +
            (s['id'] == _currentDetail['tramo_activo_id']
                ? _productionBoxes
                : (s['cajones_reales'] as num?)?.toInt() ?? 0);
      }
    }
    return totals;
  }

  List<Map<String, dynamic>> get _segments =>
      workMaps(_currentDetail['tramos']);
  bool get _canSubmitAction => switch (widget.action) {
    'reportar' => [
      'en_curso',
      'pausada',
      'finalizada',
    ].contains(_currentDetail['estado']),
    'evidencia' => ['en_curso', 'pausada'].contains(_currentDetail['estado']),
    'finalizar' => _currentDetail['estado'] == 'en_curso',
    'cambiar_tipo' => _currentDetail['estado'] == 'en_curso',
    'no_realizar' => [
      'pendiente',
      'devuelta',
      'en_curso',
      'pausada',
    ].contains(_currentDetail['estado']),
    _ => true,
  };
  bool _picking = false;
  String? _error;
  bool get _closing => widget.action == 'finalizar';
  bool get _reporting => widget.action == 'reportar';
  bool get _allowsPhotos =>
      _reporting ||
      widget.action == 'evidencia' ||
      (_closing && !widget.vacios);
  List<Map<String, dynamic>> get _reasons =>
      workMaps(widget.config['motivos_pausa']);
  int get _maxPhotos => (widget.config['max_fotos'] as num?)?.toInt() ?? 5;
  int get _maxBytes =>
      (widget.config['max_foto_bytes'] as num?)?.toInt() ?? 5242880;
  @override
  void initState() {
    super.initState();
    if (widget.detail['unidad_asignacion'] == 'cajones') {
      _productionUnit = 'cajones';
    }
    if (_closing && widget.vacios) _type = widget.detail['tipo'] as String?;
    if (_reporting && _usesSegments) {
      _segment = (_currentDetail['tramo_activo_id'] as num?)?.toInt();
      if (!_segments.any((s) => s['id'] == _segment)) _segment = null;
    }
  }

  @override
  void dispose() {
    for (final controller in [
      _observation,
      _segmentObservation,
      _quantity,
      _extra,
      _truck,
      _client,
      _reference,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  String? _integer(String? text, int max) {
    final value = int.tryParse(text ?? '');
    return value == null || value < 0 || value > max
        ? 'Ingresá un entero entre 0 y $max.'
        : null;
  }

  Future<void> _pick(ImageSource source) async {
    if (_picking || _photos.length >= _maxPhotos) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final file = await (widget.imagePicker ?? ImagePicker()).pickImage(
        source: source,
        imageQuality: 90,
        requestFullMetadata: false,
      );
      if (file == null) return;
      final raw = await file.readAsBytes();
      if (raw.length > _maxBytes) {
        throw const FormatException('La foto supera los 5 MiB permitidos.');
      }
      final decoder = img.findDecoderForData(raw);
      final info = decoder?.startDecode(raw);
      if (info == null) {
        throw const FormatException(
          'Usá una foto JPG, PNG o WEBP. Convertí las fotos HEIC antes de adjuntarlas.',
        );
      }
      if (info.width * info.height > 20000000) {
        throw const FormatException(
          'La foto supera los 20 megapíxeles permitidos.',
        );
      }
      final decoded = decoder!.decodeFrame(0);
      if (decoded == null) {
        throw const FormatException('No se pudo leer la fotografía.');
      }
      // Snapshot canonical JPEG bytes once. Every retry uses these exact bytes.
      final oriented = img.bakeOrientation(decoded);
      final resized = oriented.width > 1800 || oriented.height > 1800
          ? img.copyResize(
              oriented,
              width: oriented.width >= oriented.height ? 1800 : null,
              height: oriented.height > oriented.width ? 1800 : null,
            )
          : oriented;
      final bytes = Uint8List.fromList(img.encodeJpg(resized, quality: 88));
      if (bytes.length > _maxBytes ||
          _photos.fold<int>(bytes.length, (sum, p) => sum + p.length) >
              26 * 1024 * 1024) {
        throw const FormatException(
          'Las fotografías superan el tamaño permitido.',
        );
      }
      if (mounted) setState(() => _photos.add(bytes));
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = e is FormatException
              ? e.message
              : 'No se pudo abrir la cámara o galería. Revisá los permisos.',
        );
      }
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _submit() async {
    if (_sendingAction || _picking) return;
    if (_retryCommand != null) {
      await _sendCommand(_retryCommand!);
      return;
    }
    if (!_form.currentState!.validate()) {
      _showError('Revisá los campos marcados antes de enviar.');
      return;
    }
    final data = <String, dynamic>{};
    final observation = _observation.text.trim();
    final quantity = int.tryParse(_quantity.text);
    String? error;
    if (widget.action == 'iniciar' && widget.vacios && !_assignedType) {
      data['tipo_envases'] = _type;
    }
    if (widget.action == 'pausar') {
      data.addAll({'motivo_id': _reason, 'observacion': observation});
      final reason = _reasons.where((r) => r['id'] == _reason).firstOrNull;
      if (reason == null) error = 'Seleccioná el motivo de pausa.';
      if (workFlag(reason?['requiere_observacion']) && observation.isEmpty) {
        error = 'Este motivo requiere una observación.';
      }
    }
    if (widget.action == 'no_realizar') {
      data['observacion'] = observation;
      if (observation.isEmpty) error = 'Explicá por qué no se pudo realizar.';
    }
    if (widget.action == 'evidencia') {
      data['observacion'] = observation;
      if (observation.isEmpty && _photos.isEmpty) {
        error = 'Agregá una observación o una foto.';
      }
    }
    if (_reporting) {
      data.addAll({
        'tipo': _report,
        'descripcion': observation,
        'camion': _truck.text.trim(),
        'cliente': _client.text.trim(),
        'referencia': _reference.text.trim(),
      });
      if (_usesSegments) {
        if (!_segments.any((s) => s['id'] == _segment)) {
          error = 'Seleccioná el lote al que corresponde el reporte.';
        } else {
          data['tramo_id'] = _segment;
        }
      }
      if (observation.isEmpty) error = 'Describí el reporte.';
      if (_report == 'faltante') {
        data.addAll({'cantidad': quantity, 'unidad': _unit});
        if (quantity == null || quantity <= 0) {
          error = 'El faltante debe tener una cantidad positiva.';
        }
        if (_photos.isEmpty) error = 'El faltante requiere al menos una foto.';
      }
    }
    if (_segmentProduction) {
      final active = _activeSegment;
      final extra = _productionBoxes % 50;
      data.addAll({
        'pallets_completos': _productionBoxes ~/ 50,
        'cajones_adicionales': extra,
        'observacion_tramo': _segmentObservation.text.trim(),
      });
      if (active == null || active['fin'] != null) {
        error = 'No hay un lote activo. Actualizá la asignación.';
      }
      if (quantity == 0 &&
          extra == 0 &&
          _segmentObservation.text.trim().isEmpty) {
        error = 'Explicá por qué este lote no tuvo producción.';
      }
      if (_changing) data['tipo_envases'] = _type;
      if (_closing) {
        data['desglose'] = _breakdown;
        final total = _breakdown.values.fold<int>(0, (a, b) => a + b);
        if (total > 2000000000) {
          error = 'El total supera la cantidad permitida.';
        }
        if (total !=
                ((_currentDetail['pallets_asignados'] as num) * 50).round() &&
            observation.isEmpty) {
          error =
              'Explicá la diferencia entre el objetivo y la producción total.';
        }
      }
    }
    if (_closing) {
      data['observacion'] = observation;
      if (widget.vacios && !_usesSegments) {
        final extra = _productionBoxes % 50;
        data.addAll({
          'pallets_completos': _productionBoxes ~/ 50,
          'cajones_adicionales': extra,
          if (!_assignedType) 'tipo_envases': _type,
        });
        if (_productionBoxes !=
                ((widget.detail['pallets_asignados'] as num) * 50).round() &&
            observation.isEmpty) {
          error =
              'Explicá la diferencia entre el objetivo y la producción real.';
        }
      } else if (!widget.vacios) {
        data['resultado'] = _result;
        final hasUnit = '${widget.detail['unidad'] ?? ''}'.isNotEmpty;
        if (hasUnit && _result != 'no_realizada') {
          data['cantidad_real'] = quantity;
        }
        if ((_result != 'completa' ||
                (hasUnit &&
                    widget.detail['cantidad'] != null &&
                    quantity != widget.detail['cantidad'])) &&
            observation.isEmpty) {
          error = 'Explicá el resultado o la diferencia con el objetivo.';
        }
        final currentPhoto = workMaps(widget.detail['evidencias']).any(
          (e) =>
              e['intento'] == widget.detail['intento'] &&
              workMaps(e['fotos']).isNotEmpty,
        );
        if (_result == 'completa' &&
            workFlag(widget.detail['foto_requerida']) &&
            !currentPhoto &&
            _photos.isEmpty) {
          error = 'Completá la tarea con una foto del intento actual.';
        }
      }
    }
    if (error != null) {
      _showError(error);
      return;
    }
    if (widget.onSend != null) {
      await _sendCommand(
        WorkCommand(
          action: widget.action,
          body: {
            ...widget.makeBody(data),
            'revision': _currentDetail['revision'],
          },
          photos: _photos,
        ),
      );
      return;
    }
    Navigator.pop(
      context,
      WorkCommand(
        action: widget.action,
        body: widget.makeBody(data),
        photos: _photos,
      ),
    );
  }

  void _showError(String message) {
    setState(() => _error = message);
  }

  Future<void> _sendCommand(WorkCommand command) async {
    setState(() {
      _sendingAction = true;
      _error = null;
    });
    FocusScope.of(context).unfocus();
    try {
      final result = await widget.onSend!(command);
      if (!mounted) return;
      if (result.error == null && result.pending == null) {
        final messenger = ScaffoldMessenger.of(context);
        Navigator.pop(context);
        messenger.showSnackBar(
          SnackBar(
            content: Text(switch (widget.action) {
              'reportar' => 'Reporte enviado correctamente.',
              'evidencia' =>
                command.photos.isEmpty
                    ? 'Observación enviada correctamente.'
                    : 'Evidencia enviada correctamente.',
              _ => 'Resultado guardado correctamente.',
            }),
          ),
        );
        return;
      }
      setState(() {
        _retryCommand = result.pending;
        if (_segmentProduction &&
            result.pending == null &&
            _currentDetail['tramo_activo_id'] !=
                result.detail['tramo_activo_id']) {
          _quantity.clear();
          _extra.text = '0';
          _segmentObservation.clear();
        }
        _currentDetail = result.detail;
        if (!_segments.any((s) => s['id'] == _segment)) _segment = null;
      });
      _showError(
        result.error ??
            'No se pudo confirmar el envío. Reintentá con los mismos datos.',
      );
    } catch (_) {
      if (mounted) {
        _retryCommand = command;
        _showError(
          'No se pudo confirmar el envío. Tus datos y fotos se conservan para reintentar.',
        );
      }
    } finally {
      if (mounted) setState(() => _sendingAction = false);
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    int max = 2000,
    bool integer = false,
    int? limit,
  }) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextFormField(
      controller: controller,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      keyboardType: integer ? TextInputType.number : TextInputType.multiline,
      onChanged: integer && _segmentProduction ? (_) => setState(() {}) : null,
      minLines: 1,
      maxLines: controller == _observation ? 4 : 1,
      maxLength: integer ? null : max,
      buildCounter:
          (context, {required currentLength, required isFocused, maxLength}) =>
              maxLength != null && currentLength > maxLength * .8
              ? Text('$currentLength/$maxLength')
              : null,
      validator: (value) => integer
          ? _integer(value, limit ?? 1000000)
          : (value?.length ?? 0) > max
          ? 'Máximo $max caracteres.'
          : null,
    ),
  );
  @override
  Widget build(BuildContext context) {
    final title = const {
      'iniciar': 'Iniciar',
      'pausar': 'Pausar',
      'reanudar': 'Reanudar',
      'finalizar': 'Finalizar',
      'cambiar_tipo': 'Cerrar lote y comenzar otro',
      'evidencia': 'Agregar evidencia',
      'reportar': 'Agregar reporte',
      'no_realizar': 'No realizada',
    }[widget.action]!;
    return PopScope(
      canPop: !_picking && !_sendingAction,
      child: _WorkFormShell(
        title: title,
        expanded: _allowsPhotos || _closing || _changing,
        content: SizedBox(
          width: 480,
          child: IgnorePointer(
            ignoring: _sendingAction || _retryCommand != null,
            child: Form(
              key: _form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_reporting && _usesSegments) ...[
                    DropdownButtonFormField<int>(
                      key: ValueKey(
                        'report-segment-$_segment-${_currentDetail['revision']}',
                      ),
                      initialValue: _segment,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Lote del reporte',
                      ),
                      items: _segments
                          .map(
                            (s) => DropdownMenuItem(
                              value: (s['id'] as num).toInt(),
                              child: Text(
                                'Lote #${s['id']} · ${s['tipo']} · ${s['fin'] == null ? 'Actual' : 'Cerrado'}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (value) => setState(() => _segment = value),
                      validator: (value) => value == null
                          ? 'Elegí el lote donde detectaste el problema.'
                          : null,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (widget.action == 'iniciar' || widget.action == 'reanudar')
                    const Text(
                      'El tiempo se registra al confirmar. Cerrar la app no pausa la actividad.',
                    ),
                  if (_segmentProduction) ...[
                    Text(
                      'Lote actual: ${_activeSegment?['tipo'] ?? 'Sin lote activo'}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const Text(
                      'Ingresá solo lo producido en este lote. Los lotes anteriores ya están guardados. Mixtos no se vuelve a contar como propios o competencia.',
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (widget.vacios &&
                      _assignedType &&
                      (widget.action == 'iniciar' || _closing))
                    Text('Tipo asignado: ${_currentDetail['tipo']}'),
                  if (widget.vacios &&
                      !_assignedType &&
                      (widget.action == 'iniciar' ||
                          _changing ||
                          (_closing && !_usesSegments)))
                    DropdownButtonFormField<String>(
                      initialValue: _type,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: _changing
                            ? 'Tipo del próximo lote'
                            : 'Tipo de envases',
                      ),
                      items:
                          (widget.config['tipos'] as List? ??
                                  ['propios', 'competencia', 'mixtos'])
                              .map(
                                (t) => DropdownMenuItem(
                                  value: '$t',
                                  child: Text('$t'),
                                ),
                              )
                              .toList(),
                      validator: (v) =>
                          v == null ? 'Seleccioná el tipo real.' : null,
                      onChanged: (v) => setState(() => _type = v),
                    ),
                  if (widget.action == 'pausar')
                    DropdownButtonFormField<int>(
                      initialValue: _reason,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Motivo de pausa',
                      ),
                      items: _reasons
                          .map(
                            (r) => DropdownMenuItem(
                              value: (r['id'] as num).toInt(),
                              child: Text('${r['nombre']}'),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setState(() => _reason = v),
                      validator: (v) =>
                          v == null ? 'Seleccioná un motivo.' : null,
                    ),
                  if (_closing && !widget.vacios)
                    DropdownButtonFormField<String>(
                      initialValue: _result,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Resultado'),
                      items: const [
                        DropdownMenuItem(
                          value: 'completa',
                          child: Text('Completa'),
                        ),
                        DropdownMenuItem(
                          value: 'incompleta',
                          child: Text('Incompleta'),
                        ),
                        DropdownMenuItem(
                          value: 'no_realizada',
                          child: Text('No realizada'),
                        ),
                      ],
                      onChanged: (v) => setState(() => _result = v!),
                    ),
                  if (_reporting)
                    DropdownButtonFormField<String>(
                      initialValue: _report,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Tipo de reporte',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'observacion',
                          child: Text('Observación'),
                        ),
                        DropdownMenuItem(
                          value: 'faltante',
                          child: Text('Faltante'),
                        ),
                      ],
                      onChanged: (v) => setState(() => _report = v!),
                    ),
                  if ((_closing || _changing) && widget.vacios)
                    DropdownButtonFormField<String>(
                      initialValue: _productionUnit,
                      decoration: const InputDecoration(
                        labelText: 'Cargar producción en',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'pallets',
                          child: Text('Pallets'),
                        ),
                        DropdownMenuItem(
                          value: 'cajones',
                          child: Text('Cajones'),
                        ),
                      ],
                      onChanged: (value) => setState(() {
                        if (value == null || value == _productionUnit) return;
                        final total = _productionBoxes;
                        if (_quantity.text.isNotEmpty) {
                          _quantity.text =
                              '${value == 'cajones' ? total : total ~/ 50}';
                        }
                        _extra.text = '${value == 'cajones' ? 0 : total % 50}';
                        _productionUnit = value;
                      }),
                    ),
                  if (_changing ||
                      (_closing &&
                          (widget.vacios ||
                              ('${widget.detail['unidad'] ?? ''}'.isNotEmpty &&
                                  _result != 'no_realizada'))) ||
                      (_reporting && _report == 'faltante'))
                    _field(
                      _quantity,
                      widget.vacios && (_closing || _changing)
                          ? (_productionUnit == 'cajones'
                                ? 'Cajones totales'
                                : 'Pallets completos')
                          : 'Cantidad ${_closing ? widget.detail['unidad'] : ''}',
                      integer: true,
                      limit:
                          widget.vacios &&
                              (_closing || _changing) &&
                              _productionUnit == 'cajones'
                          ? 50000000
                          : 1000000,
                    ),
                  if ((_closing || _changing) &&
                      widget.vacios &&
                      _productionUnit == 'pallets')
                    _field(
                      _extra,
                      'Cajones adicionales (0 a 49)',
                      integer: true,
                      limit: 49,
                    ),
                  if (_reporting && _report == 'faltante')
                    DropdownButtonFormField<String>(
                      initialValue: _unit,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Unidad del faltante',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'envases',
                          child: Text('Envases'),
                        ),
                        DropdownMenuItem(
                          value: 'cajones',
                          child: Text('Cajones'),
                        ),
                      ],
                      onChanged: (v) => setState(() => _unit = v!),
                    ),
                  if (_segmentProduction)
                    _field(
                      _segmentObservation,
                      'Observación del lote (obligatoria si produjo cero)',
                    ),
                  if (_segmentProduction && _closing) ...[
                    const SizedBox(height: 16),
                    Text(
                      'Confirmá el total de la clasificación',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const Text(
                      'Incluye los lotes anteriores y este último lote.',
                    ),
                    for (final entry in _breakdown.entries)
                      Text(
                        '${entry.key}: ${entry.value ~/ 50} pallets + ${entry.value % 50} cajones',
                      ),
                    Text(
                      'Total: ${_breakdown.values.fold<int>(0, (a, b) => a + b)} cajones · Objetivo: ${_currentDetail['cantidad_asignada'] ?? _currentDetail['pallets_asignados']} ${_currentDetail['unidad_asignacion'] ?? 'pallets'}',
                    ),
                  ],
                  if (![
                    'iniciar',
                    'reanudar',
                    'cambiar_tipo',
                  ].contains(widget.action))
                    _field(
                      _observation,
                      _reporting
                          ? 'Descripción'
                          : _segmentProduction
                          ? 'Observación del total (si difiere del objetivo)'
                          : 'Observación',
                    ),
                  if (_allowsPhotos) ...[
                    Text(
                      'Fotos (${_photos.length}/$_maxPhotos)${_reporting && _report == 'faltante' ? ' · Al menos una obligatoria' : ''}',
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: _picking || _photos.length >= _maxPhotos
                              ? null
                              : () => _pick(ImageSource.camera),
                          icon: const Icon(Icons.camera_alt_outlined),
                          label: const Text('Cámara'),
                        ),
                        OutlinedButton.icon(
                          onPressed: _picking || _photos.length >= _maxPhotos
                              ? null
                              : () => _pick(ImageSource.gallery),
                          icon: const Icon(Icons.photo_library_outlined),
                          label: const Text('Galería'),
                        ),
                      ],
                    ),
                    if (_picking) const LinearProgressIndicator(),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (var i = 0; i < _photos.length; i++)
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Image.memory(
                                _photos[i],
                                width: 80,
                                height: 80,
                                fit: BoxFit.cover,
                              ),
                              TextButton(
                                onPressed: _picking
                                    ? null
                                    : () => setState(() => _photos.removeAt(i)),
                                child: const Text('Quitar'),
                              ),
                            ],
                          ),
                      ],
                    ),
                  ],
                  if (_reporting)
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      maintainState: true,
                      title: const Text('Origen del reporte'),
                      subtitle: const Text(
                        'Opcional · Camión, cliente o referencia',
                      ),
                      children: [
                        _field(_truck, 'Camión (opcional)', max: 120),
                        _field(_client, 'Cliente (opcional)', max: 200),
                        _field(_reference, 'Referencia (opcional)', max: 120),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          if (_error != null)
            SizedBox(
              width: double.infinity,
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (_retryCommand != null)
            const SizedBox(
              width: double.infinity,
              child: Text(
                'El resultado del envío todavía no está confirmado. Reintentá el mismo envío; los datos y fotos se conservan.',
              ),
            ),
          TextButton(
            onPressed: _picking || _sendingAction
                ? null
                : () => Navigator.pop(context),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed:
                _picking ||
                    _sendingAction ||
                    (_retryCommand == null && !_canSubmitAction)
                ? null
                : _submit,
            key: const ValueKey('work-action-submit'),
            child: Text(
              _sendingAction
                  ? 'Enviando…'
                  : _retryCommand != null
                  ? 'Reintentar envío'
                  : switch (widget.action) {
                      'reportar' => 'Enviar reporte',
                      'evidencia' => 'Guardar evidencia',
                      'finalizar' => 'Finalizar tarea',
                      'no_realizar' => 'Informar motivo',
                      _ => title,
                    },
            ),
          ),
        ],
      ),
    );
  }
}
