import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import '../../../domain/entities/pdv_entity.dart';
import '../../../domain/entities/visita_entity.dart';
import '../bloc/pdv_bloc.dart';
import '../bloc/visita_bloc.dart';
import '../bloc/connectivity_cubit.dart';
import '../widgets/offline_banner.dart';

class PdvListPage extends StatefulWidget {
  const PdvListPage({super.key});

  @override
  State<PdvListPage> createState() => _PdvListPageState();
}

class _PdvListPageState extends State<PdvListPage> {
  final _searchCtrl = TextEditingController();
  List<VisitaEntity> _cachedVisitas = const [];
  VisitaEntity? _cachedActiva;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    context.read<PdvBloc>().add(const PdvLoadRequested());
    context.read<VisitaBloc>().add(const VisitaLoadRequested());
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _isSameLocalDay(DateTime dt, DateTime today) {
    final local = dt.toLocal();
    return local.year == today.year &&
        local.month == today.month &&
        local.day == today.day;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Puntos de Venta'),
        leading: Navigator.canPop(context)
            ? null
            : IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => context.go('/home'),
              ),
        actions: [
          BlocBuilder<ConnectivityCubit, bool>(
            builder: (_, online) => Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Icon(
                online ? Icons.wifi : Icons.wifi_off,
                color: online ? Colors.green : Colors.orange,
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          const OfflineBanner(),
          Padding(
            padding: const EdgeInsets.all(12),
            child: SearchBar(
              controller: _searchCtrl,
              hintText: 'Buscar por nombre, código o ciudad',
              leading: const Icon(Icons.search),
              onChanged: (q) =>
                  context.read<PdvBloc>().add(PdvSearchChanged(q)),
            ),
          ),
          Expanded(
            child: BlocBuilder<VisitaBloc, VisitaState>(
              builder: (context, visitaState) {
                if (visitaState is VisitaLoaded) {
                  _cachedVisitas = visitaState.visitas;
                  _cachedActiva = visitaState.visitaActiva;
                }

                final today = DateTime.now();
                final activaPdvId = _cachedActiva?.pdvId;
                final visitadosHoyIds = _cachedVisitas
                    .where((v) =>
                        v.estaCompletada &&
                        _isSameLocalDay(v.timestampFin ?? v.timestampInicio, today))
                    .map((v) => v.pdvId)
                    .toSet();

                return BlocBuilder<PdvBloc, PdvState>(
                  builder: (context, state) {
                    if (state is PdvLoading) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (state is PdvError) {
                      return Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.error_outline, size: 48),
                            const SizedBox(height: 8),
                            Text(state.message),
                            const SizedBox(height: 12),
                            ElevatedButton(
                              onPressed: _load,
                              child: const Text('Reintentar'),
                            ),
                          ],
                        ),
                      );
                    }
                    if (state is PdvLoaded) {
                      if (state.filtered.isEmpty) {
                        return const Center(child: Text('No se encontraron PDVs.'));
                      }

                      // Ordenar: En curso primero, luego Pendientes, luego Visitados hoy
                      final ordered = List<PdvEntity>.from(state.filtered)
                        ..sort((a, b) {
                          int rank(PdvEntity p) {
                            if (p.id == activaPdvId) return 0;
                            if (visitadosHoyIds.contains(p.id)) return 2;
                            return 1;
                          }
                          final r = rank(a).compareTo(rank(b));
                          return r != 0 ? r : a.nombre.compareTo(b.nombre);
                        });

                      return RefreshIndicator(
                        onRefresh: () async => _load(),
                        child: ListView.builder(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          itemCount: ordered.length,
                          itemBuilder: (_, i) {
                            final pdv = ordered[i];
                            final esEnCurso = pdv.id == activaPdvId;
                            final esVisitado = !esEnCurso && visitadosHoyIds.contains(pdv.id);

                            final Color statusColor = esEnCurso
                                ? const Color(0xFF00695C)
                                : esVisitado
                                    ? const Color(0xFF16A34A)
                                    : const Color(0xFFD97706);
                            final Color statusBg = esEnCurso
                                ? const Color(0xFFE0F2F1)
                                : esVisitado
                                    ? const Color(0xFFDCFCE7)
                                    : const Color(0xFFFEF3C7);
                            final String statusLabel = esEnCurso
                                ? 'En curso'
                                : esVisitado
                                    ? 'Visitado'
                                    : 'Pendiente';
                            final IconData statusIcon = esEnCurso
                                ? Icons.play_circle_fill_rounded
                                : esVisitado
                                    ? Icons.check_circle_rounded
                                    : Icons.schedule_rounded;

                            return Card(
                              elevation: esEnCurso ? 2 : 1,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: BorderSide(
                                  color: esEnCurso
                                      ? const Color(0xFF00695C)
                                      : esVisitado
                                          ? const Color(0xFFBBF7D0)
                                          : const Color(0xFFE2E8F0),
                                  width: esEnCurso ? 1.5 : 1,
                                ),
                              ),
                              color: esEnCurso
                                  ? const Color(0xFFF0FDFA)
                                  : Colors.white,
                              child: ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: statusBg,
                                  child: Icon(statusIcon, color: statusColor, size: 22),
                                ),
                                title: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        pdv.nombre,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                          color: esVisitado
                                              ? const Color(0xFF475569)
                                              : const Color(0xFF0F172A),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 3),
                                      decoration: BoxDecoration(
                                        color: statusBg,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Text(
                                        statusLabel,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: statusColor,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                subtitle: Text(
                                  '${pdv.codigo}  •  ${pdv.ciudad}  •  ${pdv.direccion}',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () async {
                                  await context.push('/pdv/${pdv.id}');
                                  if (mounted) _load();
                                },
                              ),
                            );
                          },
                        ),
                      );
                    }
                    return const SizedBox.shrink();
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
