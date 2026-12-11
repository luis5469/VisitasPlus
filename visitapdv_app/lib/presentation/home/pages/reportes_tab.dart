import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../core/di/injection.dart';
import '../../../data/models/dashboard_model.dart';
import '../../../domain/entities/user_entity.dart';
import '../../auth/bloc/auth_bloc.dart';
import '../../auth/bloc/auth_state.dart';
import '../../dashboard/bloc/dashboard_bloc.dart';
import '../../dashboard/bloc/dashboard_event.dart';
import '../../dashboard/bloc/dashboard_state.dart';

class ReportesTab extends StatefulWidget {
  final ValueListenable<int>? refreshListenable;
  const ReportesTab({super.key, this.refreshListenable});

  @override
  State<ReportesTab> createState() => _ReportesTabState();
}

class _ReportesTabState extends State<ReportesTab> {
  late final DashboardBloc _dashboardBloc;
  String? _loadedForUserId;

  static const _categoryColors = [
    Color(0xFF8D4A36),
    Color(0xFF26A69A),
    Color(0xFF5B21B6),
    Color(0xFFD97706),
    Color(0xFF0284C7),
    Color(0xFF747876),
  ];

  @override
  void initState() {
    super.initState();
    _dashboardBloc = getIt<DashboardBloc>();
    widget.refreshListenable?.addListener(_loadCurrentMonth);
    _loadCurrentMonth();
  }

  @override
  void dispose() {
    widget.refreshListenable?.removeListener(_loadCurrentMonth);
    _dashboardBloc.close();
    super.dispose();
  }

  (DateTime, DateTime) _currentMonthRange() {
    final now = DateTime.now();
    final desde = DateTime.utc(now.year, now.month, 1);
    final hasta = DateTime.utc(now.year, now.month + 1, 0, 23, 59, 59);
    return (desde, hasta);
  }

  void _loadCurrentMonth() {
    final authState = context.read<AuthBloc>().state;
    if (authState is AuthAuthenticated) {
      _loadedForUserId = authState.user.userId;
    }
    final (desde, hasta) = _currentMonthRange();
    _dashboardBloc.add(LoadDashboard(desde: desde, hasta: hasta));
  }

  Future<void> _onRefresh() async {
    final (desde, hasta) = _currentMonthRange();
    _dashboardBloc.add(LoadDashboard(desde: desde, hasta: hasta));
    await _dashboardBloc.stream
        .firstWhere((s) => s is DashboardLoaded || s is DashboardError)
        .timeout(const Duration(seconds: 15), onTimeout: () => _dashboardBloc.state);
  }

  String _scopeLabel(UserEntity? user) {
    if (user == null) return 'Mis estadísticas';
    if (user.isAdmin) return 'Vista general (todos los niveles)';
    if (user.isSupervisor) return 'Mi equipo y zona';
    return 'Mis estadísticas';
  }

  String _cumplimientoSubtitle(UserEntity? user) {
    if (user != null && user.isAdmin) {
      return 'Visitas globales realizadas contra la planificación del mes en curso.';
    }
    if (user != null && user.isSupervisor) {
      return 'Visitas de tu equipo contra la planificación del mes en curso.';
    }
    return 'Tus visitas realizadas contra tu planificación del mes en curso.';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final authState = context.watch<AuthBloc>().state;
    final user = authState is AuthAuthenticated ? authState.user : null;

    return BlocListener<AuthBloc, AuthState>(
      listener: (context, state) {
        if (state is AuthAuthenticated && state.user.userId != _loadedForUserId) {
          _loadCurrentMonth();
        }
      },
      child: BlocProvider.value(
        value: _dashboardBloc,
        child: Scaffold(
          appBar: AppBar(
            title: const Text('Reportes de Gestión'),
            elevation: 0,
            backgroundColor: Colors.transparent,
            actions: [
              IconButton(
                tooltip: 'Actualizar reportes',
                onPressed: _loadCurrentMonth,
                icon: const Icon(Icons.refresh_rounded),
              ),
            ],
          ),
          body: BlocBuilder<DashboardBloc, DashboardState>(
            builder: (context, state) {
              if (state is DashboardInitial || state is DashboardLoading) {
                return const Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 12),
                      Text(
                        'Cargando estadísticas...',
                        style: TextStyle(color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                );
              }

              if (state is DashboardError) {
                return Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.error_outline_rounded, size: 48, color: Color(0xFFDC2626)),
                        const SizedBox(height: 12),
                        Text(
                          'No se pudieron cargar los reportes',
                          style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          state.mensaje,
                          style: tt.bodySmall?.copyWith(color: const Color(0xFF64748B)),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _loadCurrentMonth,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Reintentar'),
                        ),
                      ],
                    ),
                  ),
                );
              }

              if (state is! DashboardLoaded) {
                return const SizedBox.shrink();
              }

              final data = state.data;
              final kpis = data.kpis;
              final hasAgenda = kpis.totalAgendado > 0;
              final pct = hasAgenda ? kpis.porcentajeCumplimientoAgenda.clamp(0.0, 100.0) : 0.0;
              final completadasAgenda = hasAgenda
                  ? ((kpis.totalAgendado * pct) / 100).round().clamp(0, kpis.totalAgendado)
                  : 0;
              final pendientes = hasAgenda
                  ? (kpis.totalAgendado - completadasAgenda).clamp(0, kpis.totalAgendado)
                  : 0;

              return RefreshIndicator(
                onRefresh: _onRefresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  children: [
                    // Indicador de nivel / alcance de datos
                    _buildScopeHeader(user),
                    const SizedBox(height: 14),

                    // Card 1: Cumplimiento real del mes
                    Card(
                      color: Colors.white,
                      elevation: 1,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Cumplimiento',
                                    style: tt.titleMedium?.copyWith(
                                      fontWeight: FontWeight.bold,
                                      color: const Color(0xFF1E293B),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    _cumplimientoSubtitle(user),
                                    style: tt.bodySmall?.copyWith(color: const Color(0xFF64748B)),
                                  ),
                                  const SizedBox(height: 12),
                                  if (!hasAgenda)
                                    Text(
                                      kpis.visitasEjecutadas > 0
                                          ? 'Sin agenda programada (${kpis.visitasEjecutadas} ejecutadas)'
                                          : 'Sin visitas agendadas en el mes',
                                      style: tt.bodySmall?.copyWith(
                                        color: const Color(0xFF64748B),
                                        fontWeight: FontWeight.w500,
                                      ),
                                    )
                                  else
                                    Wrap(
                                      spacing: 14,
                                      runSpacing: 6,
                                      children: [
                                        _buildLegendDot(
                                          color: const Color(0xFF00695C),
                                          label: '${kpis.visitasEjecutadas} Ejecutadas',
                                          bold: true,
                                          tt: tt,
                                        ),
                                        _buildLegendDot(
                                          color: const Color(0xFFCBD5E1),
                                          label: '$pendientes Pendientes',
                                          bold: false,
                                          tt: tt,
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 16),
                            Stack(
                              alignment: Alignment.center,
                              children: [
                                SizedBox(
                                  width: 72,
                                  height: 72,
                                  child: CircularProgressIndicator(
                                    value: hasAgenda ? pct / 100.0 : 0.0,
                                    strokeWidth: 8,
                                    backgroundColor: const Color(0xFFE2E8F0),
                                    color: cs.primary,
                                    strokeCap: StrokeCap.round,
                                  ),
                                ),
                                Text(
                                  hasAgenda ? '${pct.toStringAsFixed(0)}%' : '—',
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF00695C),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Card 2: Resumen rápido de Novedades
                    Row(
                      children: [
                        Expanded(
                          child: _buildMiniStat(
                            label: 'Abiertas',
                            value: '${kpis.novedadesAbiertas}',
                            color: const Color(0xFF5B21B6),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _buildMiniStat(
                            label: 'Vencidas',
                            value: '${kpis.novedadesVencidas}',
                            color: kpis.novedadesVencidas > 0
                                ? const Color(0xFFDC2626)
                                : const Color(0xFF475569),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _buildMiniStat(
                            label: 'En el mes',
                            value: '${kpis.totalNovedades}',
                            color: const Color(0xFF0284C7),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Card 3: Novedades por Categoría (datos reales)
                    Card(
                      color: Colors.white,
                      elevation: 1,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: const BorderSide(color: Color(0xFFE2E8F0)),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Novedades por Categoría',
                              style: tt.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                                color: const Color(0xFF1E293B),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Distribución de incidencias reportadas en el mes en curso.',
                              style: tt.bodySmall?.copyWith(color: const Color(0xFF64748B)),
                            ),
                            const SizedBox(height: 20),
                            if (data.incidenciasPorCategoria.isEmpty)
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 12),
                                child: Center(
                                  child: Text(
                                    'No se han registrado novedades en este período.',
                                    style: TextStyle(color: Color(0xFF64748B), fontSize: 13),
                                  ),
                                ),
                              )
                            else ..._buildCategoryBars(data.incidenciasPorCategoria),
                          ],
                        ),
                      ),
                    ),

                    // Card 4: Desglose por Visitador (solo Supervisor y Administrador)
                    if (user != null && (user.isSupervisor || user.isAdmin)) ...[
                      const SizedBox(height: 14),
                      _buildTeamSection(data.eficienciaPorVisitador, tt),
                    ],

                    const SizedBox(height: 20),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildScopeHeader(UserEntity? user) {
    final isAdmin = user?.isAdmin ?? false;
    final isSupervisor = user?.isSupervisor ?? false;
    final badgeColor = isAdmin
        ? const Color(0xFF5B21B6)
        : isSupervisor
            ? const Color(0xFF0284C7)
            : const Color(0xFF00695C);
    final icon = isAdmin
        ? Icons.admin_panel_settings_outlined
        : isSupervisor
            ? Icons.groups_outlined
            : Icons.person_outline_rounded;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: badgeColor.withOpacity(0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: badgeColor.withOpacity(0.2)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: badgeColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Alcance: ${_scopeLabel(user)}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: badgeColor,
              ),
            ),
          ),
          if (user != null)
            Text(
              user.rol,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: badgeColor.withOpacity(0.85),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildLegendDot({
    required Color color,
    required String label,
    required bool bold,
    required TextTheme tt,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: tt.bodySmall?.copyWith(
            fontWeight: bold ? FontWeight.bold : FontWeight.normal,
            color: bold ? const Color(0xFF1E293B) : const Color(0xFF64748B),
          ),
        ),
      ],
    );
  }

  Widget _buildMiniStat({
    required String label,
    required String value,
    required Color color,
  }) {
    return Card(
      color: Colors.white,
      elevation: 1,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: color),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildCategoryBars(List<IncidenciaCategoriaModel> items) {
    final maxTotal = items.fold<int>(0, (m, e) => e.total > m ? e.total : m);
    final divisor = maxTotal > 0 ? maxTotal : 1;

    return List.generate(items.length, (idx) {
      final item = items[idx];
      final color = _categoryColors[idx % _categoryColors.length];
      final label = item.total == 1 ? '1 caso' : '${item.total} casos';
      return _buildCategoryBar(
        item.categoria,
        item.total / divisor,
        color,
        label,
      );
    });
  }

  Widget _buildCategoryBar(String title, double percentage, Color color, String count) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF334155),
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                count,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF64748B),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: SizedBox(
              height: 8,
              child: LinearProgressIndicator(
                value: percentage.clamp(0.0, 1.0),
                backgroundColor: const Color(0xFFF1F5F9),
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTeamSection(List<VisitadorEficienciaModel> visitadores, TextTheme tt) {
    return Card(
      color: Colors.white,
      elevation: 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Desempeño por Visitador',
              style: tt.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: const Color(0xFF1E293B),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Visitas ejecutadas frente a agenda dentro de tu alcance.',
              style: tt.bodySmall?.copyWith(color: const Color(0xFF64748B)),
            ),
            const SizedBox(height: 16),
            if (visitadores.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Center(
                  child: Text(
                    'Sin actividad de visitadores en el período.',
                    style: TextStyle(color: Color(0xFF64748B), fontSize: 13),
                  ),
                ),
              )
            else
              ...visitadores.map((v) {
                final hasAgenda = v.visitasAgendadas > 0;
                final pctLabel = hasAgenda ? '${v.porcentajeCumplimiento.toStringAsFixed(0)}%' : '—';
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              v.nombreCompleto,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF1E293B),
                              ),
                            ),
                            Text(
                              '${v.visitasCompletadas} ejecutadas · ${v.visitasAgendadas} agendadas',
                              style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE0F2F1),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          pctLabel,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF00695C),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}
