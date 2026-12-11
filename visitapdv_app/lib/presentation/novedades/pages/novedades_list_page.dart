import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/di/injection.dart';
import '../../../core/services/sync_service.dart';
import '../../../domain/entities/novedad_entity.dart';
import '../../../domain/entities/pdv_entity.dart';
import '../bloc/novedad_bloc.dart';
import '../../visitas/bloc/pdv_bloc.dart';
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
  String? _pdvFiltro;
  List<NovedadEntity> _cachedNovedades = const [];
  List<PdvEntity> _cachedPdvs = const [];
  bool _hasLoadedOnce = false;

  @override
  void initState() {
    super.initState();
    // Mostrar novedades registradas de inmediato sin ocultar estados activos
    _estadoFiltro = null;
    final pdvState = context.read<PdvBloc>().state;
    if (pdvState is PdvLoaded) {
      _cachedPdvs = pdvState.all;
    } else {
      context.read<PdvBloc>().add(const PdvLoadRequested());
    }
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

  String _resolverNombrePdv(String pdvId, Map<String, PdvEntity> pdvMap) {
    final pdv = pdvMap[pdvId];
    if (pdv != null) {
      return '${pdv.nombre} (${pdv.codigo})';
    }
    final visitaState = context.read<VisitaBloc>().state;
    if (visitaState is VisitaLoaded) {
      final v = visitaState.visitas.where((x) => x.pdvId == pdvId).firstOrNull;
      if (v != null && v.pdvNombre.isNotEmpty) {
        return v.pdvCodigo.isNotEmpty
            ? '${v.pdvNombre} (${v.pdvCodigo})'
            : v.pdvNombre;
      }
    }
    return pdvId.isNotEmpty ? 'Punto de venta ($pdvId)' : 'Punto de venta sin asignar';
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
                  _pdvFiltro = null;
                });
                _cargar();
              },
            ),
          Expanded(
            child: BlocBuilder<PdvBloc, PdvState>(
              builder: (context, pdvState) {
                if (pdvState is PdvLoaded) {
                  _cachedPdvs = pdvState.all;
                }
                final pdvMap = <String, PdvEntity>{
                  for (final p in _cachedPdvs) p.id: p,
                };

                return BlocBuilder<NovedadBloc, NovedadState>(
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

                    // Construir opciones de filtro por Punto de Venta (farmacia)
                    final pdvOpcionesMap = <String, String>{};
                    for (final p in _cachedPdvs) {
                      pdvOpcionesMap[p.id] = '${p.nombre} (${p.codigo})';
                    }
                    for (final n in _cachedNovedades) {
                      if (n.pdvId.isNotEmpty && !pdvOpcionesMap.containsKey(n.pdvId)) {
                        pdvOpcionesMap[n.pdvId] = _resolverNombrePdv(n.pdvId, pdvMap);
                      }
                    }
                    final pdvOpciones = pdvOpcionesMap.entries.toList()
                      ..sort((a, b) => a.value.compareTo(b.value));

                    final filtroPdvValido = _pdvFiltro != null &&
                            pdvOpcionesMap.containsKey(_pdvFiltro)
                        ? _pdvFiltro
                        : null;

                    final novedadesFiltradas = filtroPdvValido == null
                        ? _cachedNovedades
                        : _cachedNovedades
                            .where((n) => n.pdvId == filtroPdvValido)
                            .toList();

                    // Agrupar novedades por Punto de Venta (farmacia)
                    final gruposMap = <String, List<NovedadEntity>>{};
                    for (final n in novedadesFiltradas) {
                      gruposMap.putIfAbsent(n.pdvId, () => []).add(n);
                    }
                    final grupos = gruposMap.entries.toList()
                      ..sort((a, b) => _resolverNombrePdv(a.key, pdvMap)
                          .compareTo(_resolverNombrePdv(b.key, pdvMap)));

                    return Column(
                      children: [
                        // Selector rápido de Punto de Venta (Farmacia)
                        if (widget.visitaId == null && pdvOpciones.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                            child: DropdownButtonFormField<String?>(
                              value: filtroPdvValido,
                              isExpanded: true,
                              decoration: InputDecoration(
                                labelText: 'Filtrar por punto de venta',
                                prefixIcon: const Icon(Icons.storefront_outlined, size: 20),
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                filled: true,
                                fillColor: Colors.white,
                              ),
                              items: [
                                DropdownMenuItem<String?>(
                                  value: null,
                                  child: Text(
                                    'Todos los puntos de venta (${_cachedNovedades.length})',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                ...pdvOpciones.map((entry) {
                                  final count = _cachedNovedades
                                      .where((n) => n.pdvId == entry.key)
                                      .length;
                                  return DropdownMenuItem<String?>(
                                    value: entry.key,
                                    child: Text(
                                      count > 0
                                          ? '${entry.value} ($count)'
                                          : entry.value,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  );
                                }),
                              ],
                              onChanged: (val) =>
                                  setState(() => _pdvFiltro = val),
                            ),
                          ),
                        Expanded(
                          child: _hasLoadedOnce && novedadesFiltradas.isEmpty
                              ? RefreshIndicator(
                                  onRefresh: () async => _cargar(),
                                  child: ListView(
                                    physics:
                                        const AlwaysScrollableScrollPhysics(),
                                    children: [
                                      const SizedBox(height: 100),
                                      Center(
                                        child: Text(
                                          filtroPdvValido != null
                                              ? 'No hay novedades para este punto de venta.'
                                              : 'No hay novedades registradas.',
                                        ),
                                      ),
                                      if (filtroPdvValido != null) ...[
                                        const SizedBox(height: 8),
                                        Center(
                                          child: TextButton(
                                            onPressed: () => setState(
                                                () => _pdvFiltro = null),
                                            child: const Text(
                                                'Ver todos los puntos de venta'),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                )
                              : novedadesFiltradas.isEmpty
                                  ? const Center(
                                      child: CircularProgressIndicator())
                                  : RefreshIndicator(
                                      onRefresh: () async => _cargar(),
                                      child: ListView.builder(
                                        padding: const EdgeInsets.fromLTRB(
                                            12, 8, 12, 88),
                                        itemCount: grupos.length,
                                        itemBuilder: (context, gIndex) {
                                          final grupo = grupos[gIndex];
                                          final pdvTitulo = _resolverNombrePdv(
                                              grupo.key, pdvMap);
                                          final items = grupo.value;
                                          return Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              // Encabezado de sección por Farmacia / PDV
                                              Container(
                                                margin: EdgeInsets.only(
                                                  top: gIndex == 0 ? 4 : 14,
                                                  bottom: 8,
                                                ),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 12,
                                                        vertical: 8),
                                                decoration: BoxDecoration(
                                                  color:
                                                      const Color(0xFFE0F2F1),
                                                  borderRadius:
                                                      BorderRadius.circular(10),
                                                ),
                                                child: Row(
                                                  children: [
                                                    const Icon(
                                                      Icons.storefront_rounded,
                                                      size: 18,
                                                      color: Color(0xFF00695C),
                                                    ),
                                                    const SizedBox(width: 8),
                                                    Expanded(
                                                      child: Text(
                                                        pdvTitulo,
                                                        style: const TextStyle(
                                                          fontSize: 13,
                                                          fontWeight:
                                                              FontWeight.bold,
                                                          color:
                                                              Color(0xFF004D40),
                                                        ),
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                      ),
                                                    ),
                                                    const SizedBox(width: 8),
                                                    Container(
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                          horizontal: 8,
                                                          vertical: 2),
                                                      decoration: BoxDecoration(
                                                        color: Colors.white,
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(12),
                                                      ),
                                                      child: Text(
                                                        '${items.length}',
                                                        style: const TextStyle(
                                                          fontSize: 11,
                                                          fontWeight:
                                                              FontWeight.bold,
                                                          color:
                                                              Color(0xFF00695C),
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              // Tarjetas de novedades de esta farmacia
                                              ...items.map((n) =>
                                                  _buildNovedadCard(n)),
                                            ],
                                          );
                                        },
                                      ),
                                    ),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNovedadCard(NovedadEntity n) {
    final esOffline = !n.sincronizado || n.id.startsWith('offline_');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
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
                  maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
            if (esOffline) ...[
              const SizedBox(width: 6),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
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
