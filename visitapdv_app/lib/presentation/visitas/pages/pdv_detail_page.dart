import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../bloc/pdv_bloc.dart';
import '../bloc/visita_bloc.dart';
import '../../../domain/entities/pdv_entity.dart';
import '../../../domain/entities/visita_entity.dart';

class PdvDetailPage extends StatefulWidget {
  final String pdvId;
  const PdvDetailPage({super.key, required this.pdvId});

  @override
  State<PdvDetailPage> createState() => _PdvDetailPageState();
}

class _PdvDetailPageState extends State<PdvDetailPage> {
  PdvEntity? _pdv;
  List<VisitaEntity> _cachedVisitas = const [];
  VisitaEntity? _cachedActiva;

  @override
  void initState() {
    super.initState();
    _loadPdv();
    context.read<VisitaBloc>().add(const VisitaLoadRequested());
  }

  Future<void> _loadPdv() async {
    final repo = context.read<PdvBloc>();
    final st = repo.state;
    if (st is PdvLoaded) {
      setState(() {
        _pdv = st.all.where((p) => p.id == widget.pdvId).firstOrNull;
      });
    } else {
      repo.add(const PdvLoadRequested());
    }
  }

  bool _isSameLocalDay(DateTime dt, DateTime today) {
    final local = dt.toLocal();
    return local.year == today.year &&
        local.month == today.month &&
        local.day == today.day;
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<PdvBloc, PdvState>(
      listener: (context, state) {
        if (state is PdvLoaded) {
          setState(() {
            _pdv = state.all.where((p) => p.id == widget.pdvId).firstOrNull;
          });
        }
      },
      child: Scaffold(
        appBar: AppBar(title: Text(_pdv?.nombre ?? 'Detalle PDV')),
        body: _pdv == null
            ? const Center(child: CircularProgressIndicator())
            : _buildBody(context),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final pdv = _pdv!;
    return BlocBuilder<VisitaBloc, VisitaState>(
      builder: (context, visitaSt) {
        if (visitaSt is VisitaLoaded) {
          _cachedVisitas = visitaSt.visitas;
          _cachedActiva = visitaSt.visitaActiva;
        }
        final activa = _cachedActiva;
        final today = DateTime.now();
        final visitaCompletadaHoy = _cachedVisitas
            .where((v) =>
                v.pdvId == pdv.id &&
                v.estaCompletada &&
                _isSameLocalDay(v.timestampFin ?? v.timestampInicio, today))
            .firstOrNull;

        final esEnCursoAqui = activa != null && activa.pdvId == pdv.id;
        final timeFmt = DateFormat('HH:mm');

        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Banner de estado del PDV hoy
              if (esEnCursoAqui) ...[
                Card(
                  color: const Color(0xFFE0F2F1),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: Color(0xFF00695C)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        const Icon(Icons.play_circle_fill_rounded, color: Color(0xFF00695C)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Visita en curso',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF004D40),
                                ),
                              ),
                              Text(
                                'Iniciada a las ${timeFmt.format(activa.timestampInicio.toLocal())}',
                                style: const TextStyle(fontSize: 12, color: Color(0xFF00695C)),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ] else if (visitaCompletadaHoy != null) ...[
                Card(
                  color: const Color(0xFFDCFCE7),
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: Color(0xFF16A34A)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        const Icon(Icons.check_circle_rounded, color: Color(0xFF16A34A)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Punto de venta visitado hoy',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF14532D),
                                ),
                              ),
                              Text(
                                'Finalizada a las ${timeFmt.format((visitaCompletadaHoy.timestampFin ?? visitaCompletadaHoy.timestampInicio).toLocal())}',
                                style: const TextStyle(fontSize: 12, color: Color(0xFF166534)),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],

              _InfoRow('Código',      pdv.codigo),
              _InfoRow('Dirección',   pdv.direccion),
              _InfoRow('Ciudad',      pdv.ciudad),
              if (pdv.zona != null)        _InfoRow('Zona',         pdv.zona!),
              if (pdv.responsable != null) _InfoRow('Responsable',  pdv.responsable!),
              if (pdv.telefono != null)    _InfoRow('Teléfono',     pdv.telefono!),
              _InfoRow('Geofence',    '${pdv.geofenceMetros} m'),
              _InfoRow('Coordenadas', '${pdv.latitud}, ${pdv.longitud}'),
              const SizedBox(height: 24),

              if (esEnCursoAqui)
                Column(
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.add_alert_rounded),
                        label: const Text('Registrar Novedad'),
                        onPressed: () => context.push('/novedades/crear?visitaId=${activa.id}&pdvId=${pdv.id}'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        icon: const Icon(Icons.list_alt_rounded),
                        label: const Text('Ver novedades de esta visita'),
                        onPressed: () => context.push('/novedades?visitaId=${activa.id}'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _BtnFinalizar(activa),
                  ],
                )
              else if (visitaCompletadaHoy != null)
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.assignment_outlined),
                    label: const Text('Ver novedades de esta visita'),
                    onPressed: () =>
                        context.push('/novedades?visitaId=${visitaCompletadaHoy.id}'),
                  ),
                )
              else if (activa != null && activa.pdvId != pdv.id)
                _Aviso('Ya tienes una visita activa en ${activa.pdvNombre}. Finalízala antes de iniciar otra.')
              else
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Iniciar Visita'),
                    onPressed: () async {
                      await context.push('/visitas/iniciar/${pdv.id}');
                      if (mounted) {
                        context.read<VisitaBloc>().add(const VisitaLoadRequested());
                      }
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label, value;
  const _InfoRow(this.label, this.value);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            SizedBox(
              width: 110,
              child: Text('$label:', style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
            Expanded(child: Text(value)),
          ],
        ),
      );
}

class _Aviso extends StatelessWidget {
  final String msg;
  const _Aviso(this.msg);
  @override
  Widget build(BuildContext context) => Card(
        color: Colors.orange.shade50,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            const Icon(Icons.warning, color: Colors.orange),
            const SizedBox(width: 8),
            Expanded(child: Text(msg)),
          ]),
        ),
      );
}

class _BtnFinalizar extends StatelessWidget {
  final VisitaEntity visita;
  const _BtnFinalizar(this.visita);
  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          icon: const Icon(Icons.stop),
          label: const Text('Finalizar Visita'),
          style: FilledButton.styleFrom(backgroundColor: Colors.red),
          onPressed: () => context.push('/visitas/finalizar/${visita.id}'),
        ),
      );
}
