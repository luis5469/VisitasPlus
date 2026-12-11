import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/di/injection.dart';
import '../../../core/services/sync_service.dart';
import '../../../domain/entities/novedad_entity.dart';
import '../bloc/novedad_bloc.dart';
import '../../visitas/bloc/visita_bloc.dart';
import '../widgets/estado_badge.dart';
import '../widgets/filtro_bar.dart';

class NovedadesListPage extends StatefulWidget {
  final String? visitaId;
  const NovedadesListPage({super.key, this.visitaId});

  @override
  State<NovedadesListPage> createState() => _NovedadesListPageState();
}

class _NovedadesListPageState extends State<NovedadesListPage> {
  String? _estadoFiltro;
  String? _categoriaFiltro;
  List<NovedadEntity> _cachedNovedades = const [];
  bool _hasLoadedOnce = false;

  @override
  void initState() {
    super.initState();
    // Mostrar novedades registradas de inmediato sin ocultar estados activos
    _estadoFiltro = null;
    _cargar();
  }

  void _cargar() {
    if (widget.visitaId != null) {
      context.read<NovedadBloc>().add(
            NovedadByVisitaRequested(widget.visitaId!));
    } else {
      context.read<NovedadBloc>().add(NovedadLoadRequested(
            estado: _estadoFiltro,
            categoria: _categoriaFiltro,
          ));
    }
  }

  bool _puedeEditar(NovedadEntity n) {
    if (!n.sincronizado || n.id.startsWith('offline_')) return false;
    final e = n.estado.toLowerCase();
    return e != 'cerrada' && e != 'cancelada';
  }

  Future<void> _sincronizarAhora() async {
    final synced = await getIt<SyncService>().syncAll(resetRetries: true);
    if (!mounted) return;
    _cargar();
    final remaining = getIt<SyncService>().pendingCount;
    final msg = synced > 0
        ? 'Se subieron $synced registro(s) pendiente(s).'
        : remaining > 0
            ? 'Aún quedan $remaining registro(s) pendientes. Verifica tu conexión.'
            : 'Todo está sincronizado.';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Novedades'),
        leading: Navigator.canPop(context)
            ? null
            : IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => context.go('/home'),
              ),
        actions: [
          IconButton(
            icon: const Icon(Icons.filter_list),
            onPressed: _mostrarFiltros,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.add),
        label: const Text('Nueva'),
        onPressed: () async {
          final visitaState = context.read<VisitaBloc>().state;
          final activa = visitaState is VisitaLoaded ? visitaState.visitaActiva : null;

          if (activa != null) {
            await context.push('/novedades/crear?visitaId=${activa.id}&pdvId=${activa.pdvId}');
            if (mounted) _cargar();
          } else {
            showDialog<void>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Row(
                  children: [
                    Icon(Icons.warning_amber_rounded, color: Colors.orange),
                    SizedBox(width: 8),
                    Text('Sin Visita Activa'),
                  ],
                ),
                content: const Text(
                  'Para registrar una novedad debes iniciar una visita en un Punto de Venta. ¿Deseas ir al listado de locales?',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancelar'),
                  ),
                  FilledButton(
                    onPressed: () {
                      Navigator.pop(ctx);
                      context.push('/pdv');
                    },
                    child: const Text('Ir a locales'),
                  ),
                ],
              ),
            );
          }
        },
      ),
      body: Column(
        children: [
          if (getIt<SyncService>().pendingCount > 0 ||
              _cachedNovedades.any((n) => !n.sincronizado))
            Container(
              width: double.infinity,
              color: const Color(0xFFFEF3C7),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  const Icon(Icons.cloud_upload_outlined,
                      color: Color(0xFFB45309), size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Tienes ${getIt<SyncService>().pendingCount} registro(s) guardados offline pendientes de subir.',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF92400E),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _sincronizarAhora,
                    child: const Text('Subir ahora'),
                  ),
                ],
              ),
            ),
          if (_estadoFiltro != null || _categoriaFiltro != null)
            FiltroBar(
              estado: _estadoFiltro,
              categoria: _categoriaFiltro,
              onClear: () {
                setState(() {
                  _estadoFiltro = null;
                  _categoriaFiltro = null;
                });
                _cargar();
              },
            ),
          Expanded(
            child: BlocBuilder<NovedadBloc, NovedadState>(
              builder: (context, state) {
                if (state is NovedadLoaded) {
                  _cachedNovedades = state.novedades;
                  _hasLoadedOnce = true;
                }

                if (state is NovedadLoading && !_hasLoadedOnce) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (state is NovedadError && !_hasLoadedOnce) {
                  return Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(state.message),
                        TextButton(
                            onPressed: _cargar,
                            child: const Text('Reintentar')),
                      ],
                    ),
                  );
                }

                final novedades = _cachedNovedades;
                if (_hasLoadedOnce && novedades.isEmpty) {
                  return RefreshIndicator(
                    onRefresh: () async => _cargar(),
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: const [
                        SizedBox(height: 120),
                        Center(child: Text('No hay novedades registradas.')),
                      ],
                    ),
                  );
                }
                if (novedades.isEmpty) {
                  return const Center(child: CircularProgressIndicator());
                }

                return RefreshIndicator(
                  onRefresh: () async => _cargar(),
                  child: ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: novedades.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, i) {
                      final n = novedades[i];
                      final esOffline = !n.sincronizado || n.id.startsWith('offline_');
                      return Card(
                        shape: esOffline
                            ? RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: const BorderSide(color: Color(0xFFF59E0B)),
                              )
                            : null,
                        child: ListTile(
                          leading: EstadoBadge(estado: n.estado),
                          title: Row(
                            children: [
                              Expanded(
                                child: Text(n.titulo,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis),
                              ),
                              if (esOffline) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFFEF3C7),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Text(
                                    'Offline',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFFB45309),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          subtitle: Text(
                            '${n.categoria}  •  ${n.prioridad}\n'
                            '${DateFormat('dd/MM/yyyy').format(n.fechaSeguimiento.toLocal())}'
                            '${esOffline ? '  •  Pendiente de sincronizar' : ''}',
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (n.imagenes.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(right: 4),
                                  child: Badge(
                                    label: Text('${n.imagenes.length}'),
                                    child: const Icon(Icons.image, size: 20),
                                  ),
                                ),
                              if (_puedeEditar(n))
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined, size: 20),
                                  tooltip: 'Editar novedad',
                                  onPressed: () async {
                                    await context.push(
                                      '/novedades/crear?visitaId=${n.visitaId}&pdvId=${n.pdvId}',
                                      extra: n,
                                    );
                                    if (mounted) _cargar();
                                  },
                                ),
                            ],
                          ),
                          isThreeLine: true,
                          onTap: () async {
                            if (esOffline) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                      'Esta novedad está guardada offline. Pulsa "Subir ahora" para sincronizarla con el servidor.'),
                                ),
                              );
                              return;
                            }
                            await context.push('/novedades/${n.id}');
                            if (mounted) _cargar();
                          },
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _mostrarFiltros() async {
    await showModalBottomSheet<void>(
      context: context,
      builder: (_) => _FiltroSheet(
        estadoActual: _estadoFiltro,
        categoriaActual: _categoriaFiltro,
        onAplicar: (estado, categoria) {
          setState(() {
            _estadoFiltro = estado;
            _categoriaFiltro = categoria;
          });
          _cargar();
        },
      ),
    );
  }
}

// ─── Filtro Bottom Sheet ─────────────────────────────────────────────────────
class _FiltroSheet extends StatefulWidget {
  final String? estadoActual;
  final String? categoriaActual;
  final void Function(String?, String?) onAplicar;

  const _FiltroSheet({
    this.estadoActual,
    this.categoriaActual,
    required this.onAplicar,
  });

  @override
  State<_FiltroSheet> createState() => _FiltroSheetState();
}

class _FiltroSheetState extends State<_FiltroSheet> {
  static const _estados = [
    'Abierta', 'EnProgreso', 'Resuelta', 'Cerrada', 'Reabierta', 'Vencida'
  ];
  static const _categorias = [
    'Inventario', 'Limpieza', 'Exhibición', 'Precio', 'Equipamiento', 'Otro'
  ];

  String? _estado;
  String? _categoria;

  @override
  void initState() {
    super.initState();
    _estado = widget.estadoActual;
    _categoria = widget.categoriaActual;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Estado',
              style: TextStyle(fontWeight: FontWeight.bold)),
          Wrap(
            spacing: 8,
            children: _estados
                .map((e) => ChoiceChip(
                      label: Text(e),
                      selected: _estado == e,
                      onSelected: (v) =>
                          setState(() => _estado = v ? e : null),
                    ))
                .toList(),
          ),
          const SizedBox(height: 12),
          const Text('Categoría',
              style: TextStyle(fontWeight: FontWeight.bold)),
          Wrap(
            spacing: 8,
            children: _categorias
                .map((c) => ChoiceChip(
                      label: Text(c),
                      selected: _categoria == c,
                      onSelected: (v) =>
                          setState(() => _categoria = v ? c : null),
                    ))
                .toList(),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () {
                    widget.onAplicar(null, null);
                    Navigator.pop(context);
                  },
                  child: const Text('Limpiar'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: () {
                    widget.onAplicar(_estado, _categoria);
                    Navigator.pop(context);
                  },
                  child: const Text('Aplicar'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
