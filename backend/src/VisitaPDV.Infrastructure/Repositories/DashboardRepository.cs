using Microsoft.EntityFrameworkCore;
using VisitaPDV.Application.Common.Interfaces;
using VisitaPDV.Application.Features.Dashboard.Dtos;
using VisitaPDV.Domain.Entities;
using VisitaPDV.Domain.Enums;
using VisitaPDV.Infrastructure.Persistence;

namespace VisitaPDV.Infrastructure.Repositories;

public sealed class DashboardRepository(ApplicationDbContext context) : IDashboardRepository
{
    private static string BuildPdvPlaceholder(string pdvId) => $"Sin catalogo PDV ({(pdvId.Length > 8 ? pdvId[..8] : pdvId)})";

    public async Task<IReadOnlyCollection<string>?> ResolveScopeUserIdsAsync(
        string userId, string role, CancellationToken ct = default)
    {
        if (string.Equals(role, nameof(UserRole.Administrador), StringComparison.OrdinalIgnoreCase))
            return null;

        if (string.IsNullOrWhiteSpace(userId))
            return Array.Empty<string>();

        if (string.Equals(role, nameof(UserRole.Supervisor), StringComparison.OrdinalIgnoreCase))
        {
            var supervisorZona = await context.Usuarios
                .AsNoTracking()
                .Where(u => u.Id == userId)
                .Select(u => u.ZonaId)
                .FirstOrDefaultAsync(ct);

            var teamIds = await context.Usuarios
                .AsNoTracking()
                .Where(u =>
                    u.Id == userId ||
                    u.SupervisorId == userId ||
                    (!string.IsNullOrEmpty(supervisorZona) && u.ZonaId == supervisorZona))
                .Select(u => u.Id)
                .Distinct()
                .ToListAsync(ct);

            if (!teamIds.Contains(userId))
                teamIds.Add(userId);

            return teamIds;
        }

        // Nivel 1 (Visitador u otro rol): únicamente sus propios registros
        return [userId];
    }

    private IQueryable<Novedad> ScopedNovedades(IReadOnlyCollection<string>? visitadorIds)
    {
        var query = context.Novedades.AsNoTracking();
        if (visitadorIds is null) return query;
        return query.Where(n =>
            visitadorIds.Contains(n.Visita.VisitadorId) ||
            visitadorIds.Contains(n.ResponsableSolucionId) ||
            visitadorIds.Contains(n.ResponsableSeguimientoId));
    }

    private IQueryable<Visita> ScopedVisitas(IReadOnlyCollection<string>? visitadorIds)
    {
        var query = context.Visitas.AsNoTracking();
        if (visitadorIds is null) return query;
        return query.Where(v => visitadorIds.Contains(v.VisitadorId));
    }

    private IQueryable<AgendaVisita> ScopedAgenda(IReadOnlyCollection<string>? visitadorIds)
    {
        var query = context.AgendaVisitas.AsNoTracking();
        if (visitadorIds is null) return query;
        return query.Where(a => visitadorIds.Contains(a.VisitadorId));
    }

    public async Task<DashboardKpiDto> GetKpisAsync(
        DateTime desde, DateTime hasta,
        IReadOnlyCollection<string>? visitadorIds = null,
        CancellationToken ct = default)
    {
        desde = DateTime.SpecifyKind(desde, DateTimeKind.Utc);
        hasta = DateTime.SpecifyKind(hasta, DateTimeKind.Utc);

        var novedadesQuery = ScopedNovedades(visitadorIds);
        var visitasQuery   = ScopedVisitas(visitadorIds);
        var agendaQuery    = ScopedAgenda(visitadorIds);

        // Novedades abiertas (en cualquier estado no terminal)
        var novedadesAbiertas = await novedadesQuery
            .CountAsync(n =>
                n.Estado != NovedadStatus.Resuelta &&
                n.Estado != NovedadStatus.Cerrada, ct);

        // Novedades vencidas
        var ahora = DateTime.UtcNow;
        var novedadesVencidas = await novedadesQuery
            .CountAsync(n =>
                n.FechaSeguimiento < ahora &&
                n.Estado != NovedadStatus.Resuelta &&
                n.Estado != NovedadStatus.Cerrada, ct);

        // Tiempo promedio de resolución (horas) para novedades resueltas/cerradas en el rango
        var novedadesTiempos = await novedadesQuery
            .Where(n =>
                (n.Estado == NovedadStatus.Resuelta || n.Estado == NovedadStatus.Cerrada) &&
                n.UpdatedAt >= desde && n.UpdatedAt <= hasta)
            .Select(n => new { n.CreatedAt, n.UpdatedAt })
            .ToListAsync(ct);

        var tiempoPromedio = novedadesTiempos.Count > 0
            ? novedadesTiempos.Average(n => (n.UpdatedAt - n.CreatedAt).TotalHours)
            : 0;

        // Visitas ejecutadas en el rango
        var visitasCompletadasLista = await visitasQuery
            .Where(v =>
                v.Estado == VisitStatus.Completada &&
                v.TimestampInicio >= desde && v.TimestampInicio <= hasta)
            .Select(v => new { v.VisitadorId, v.PdvId })
            .ToListAsync(ct);

        var visitasEjecutadas = visitasCompletadasLista.Count;

        // Cumplimiento agenda (cuenta tanto AgendaVisita.Completada como agendas empatadas con visitas completadas)
        var agendaLista = await agendaQuery
            .Where(a => a.FechaPlaneada >= desde && a.FechaPlaneada <= hasta)
            .Select(a => new { a.VisitadorId, a.PdvId, a.Completada })
            .ToListAsync(ct);

        var totalAgendado = agendaLista.Count;

        var disponiblesPorPar = visitasCompletadasLista
            .GroupBy(v => (v.VisitadorId, v.PdvId))
            .ToDictionary(g => g.Key, g => g.Count());

        var visitasCompletadasAgenda = 0;
        foreach (var a in agendaLista.OrderByDescending(x => x.Completada))
        {
            var key = (a.VisitadorId, a.PdvId);
            if (a.Completada)
            {
                visitasCompletadasAgenda++;
                if (disponiblesPorPar.TryGetValue(key, out var rem) && rem > 0)
                    disponiblesPorPar[key] = rem - 1;
            }
            else if (disponiblesPorPar.TryGetValue(key, out var rem) && rem > 0)
            {
                visitasCompletadasAgenda++;
                disponiblesPorPar[key] = rem - 1;
            }
        }

        var cumplimiento = totalAgendado > 0
            ? Math.Round((double)visitasCompletadasAgenda / totalAgendado * 100, 2)
            : 0;

        // Total novedades en el rango
        var totalNovedades = await novedadesQuery
            .CountAsync(n => n.CreatedAt >= desde && n.CreatedAt <= hasta, ct);

        return new DashboardKpiDto(
            NovedadesAbiertas:             novedadesAbiertas,
            NovedadesVencidas:             novedadesVencidas,
            TiempoResolucionPromedioHoras: Math.Round(tiempoPromedio, 1),
            VisitasEjecutadas:             visitasEjecutadas,
            PorcentajeCumplimientoAgenda:  cumplimiento,
            TotalAgendado:                 totalAgendado,
            TotalNovedades:                totalNovedades,
            GeneradoEn:                    DateTime.UtcNow
        );
    }

    public async Task<IEnumerable<IncidenciaCategoriaDto>> GetIncidenciasPorCategoriaAsync(
        DateTime desde, DateTime hasta,
        IReadOnlyCollection<string>? visitadorIds = null,
        CancellationToken ct = default)
    {
        var ahora = DateTime.UtcNow;

        var novedades = await ScopedNovedades(visitadorIds)
            .Where(n => n.CreatedAt >= desde && n.CreatedAt <= hasta)
            .Select(n => new { n.Categoria, n.Estado, n.FechaSeguimiento })
            .ToListAsync(ct);

        return novedades
            .GroupBy(n => n.Categoria)
            .Select(g => new IncidenciaCategoriaDto(
                Categoria: g.Key,
                Total:     g.Count(),
                Abiertas:  g.Count(n =>
                    n.Estado != NovedadStatus.Resuelta &&
                    n.Estado != NovedadStatus.Cerrada),
                Resueltas: g.Count(n =>
                    n.Estado == NovedadStatus.Resuelta ||
                    n.Estado == NovedadStatus.Cerrada),
                Vencidas:  g.Count(n =>
                    n.FechaSeguimiento < ahora &&
                    n.Estado != NovedadStatus.Resuelta &&
                    n.Estado != NovedadStatus.Cerrada)
            ))
            .OrderByDescending(x => x.Total)
            .ToList();
    }

    public async Task<IEnumerable<VisitadorEficienciaDto>> GetEficienciaPorVisitadorAsync(
        DateTime desde, DateTime hasta,
        IReadOnlyCollection<string>? visitadorIds = null,
        CancellationToken ct = default)
    {
        var visitas = await ScopedVisitas(visitadorIds)
            .Where(v => v.TimestampInicio >= desde && v.TimestampInicio <= hasta)
            .Select(v => new
            {
                v.VisitadorId,
                v.PdvId,
                Nombre   = v.Visitador.Nombre,
                Apellido = v.Visitador.Apellido,
                v.Estado,
                v.TimestampInicio,
                v.TimestampFin
            })
            .ToListAsync(ct);

        var visitasDict = visitas
            .GroupBy(v => v.VisitadorId)
            .ToDictionary(g => g.Key, g => new
            {
                NombreCompleto     = g.First().Nombre + " " + g.First().Apellido,
                VisitasCompletadas = g.Count(v => v.Estado == VisitStatus.Completada),
                TiempoPromedioMin  = g
                    .Where(v => v.Estado == VisitStatus.Completada && v.TimestampFin.HasValue)
                    .Select(v => (v.TimestampFin!.Value - v.TimestampInicio).TotalMinutes)
                    .DefaultIfEmpty(0)
                    .Average()
            });

        // Agenda por visitador
        var agendaItems = await ScopedAgenda(visitadorIds)
            .Where(a => a.FechaPlaneada >= desde && a.FechaPlaneada <= hasta)
            .Select(a => new { a.VisitadorId, a.PdvId, a.Completada })
            .ToListAsync(ct);

        var visitasCompletadasPorPar = visitas
            .Where(v => v.Estado == VisitStatus.Completada)
            .GroupBy(v => (v.VisitadorId, v.PdvId))
            .ToDictionary(g => g.Key, g => g.Count());

        var agendaGrupo = agendaItems
            .GroupBy(a => a.VisitadorId)
            .Select(g =>
            {
                var completados = 0;
                foreach (var a in g.OrderByDescending(x => x.Completada))
                {
                    var key = (a.VisitadorId, a.PdvId);
                    if (a.Completada)
                    {
                        completados++;
                        if (visitasCompletadasPorPar.TryGetValue(key, out var rem) && rem > 0)
                            visitasCompletadasPorPar[key] = rem - 1;
                    }
                    else if (visitasCompletadasPorPar.TryGetValue(key, out var rem) && rem > 0)
                    {
                        completados++;
                        visitasCompletadasPorPar[key] = rem - 1;
                    }
                }
                return new
                {
                    VisitadorId      = g.Key,
                    TotalAgendado    = g.Count(),
                    TotalCompletados = completados
                };
            })
            .ToList();

        // Novedades por visitador (a través de visita)
        var novedades = await ScopedNovedades(visitadorIds)
            .Where(n => n.CreatedAt >= desde && n.CreatedAt <= hasta)
            .Select(n => new
            {
                VisitadorId = n.Visita.VisitadorId,
                n.Estado
            })
            .ToListAsync(ct);

        var novedadesDict = novedades
            .GroupBy(n => n.VisitadorId)
            .ToDictionary(g => g.Key, g => new
            {
                TotalNovedades     = g.Count(),
                NovedadesResueltas = g.Count(n =>
                    n.Estado == NovedadStatus.Resuelta ||
                    n.Estado == NovedadStatus.Cerrada)
            });

        var agendaDict = agendaGrupo.ToDictionary(x => x.VisitadorId);

        // Unir visitadores con visitas ejecutadas o agenda programada en el período
        var allVisitadorIds = visitasDict.Keys
            .Union(agendaDict.Keys)
            .Distinct()
            .ToList();

        var missingNameIds = allVisitadorIds.Where(id => !visitasDict.ContainsKey(id)).ToList();
        var missingNames = missingNameIds.Count > 0
            ? await context.Usuarios
                .AsNoTracking()
                .Where(u => missingNameIds.Contains(u.Id))
                .Select(u => new { u.Id, Nombre = u.Nombre + " " + u.Apellido })
                .ToDictionaryAsync(u => u.Id, u => u.Nombre, ct)
            : new Dictionary<string, string>();

        return allVisitadorIds.Select(vid =>
        {
            var visita   = visitasDict.GetValueOrDefault(vid);
            var agenda   = agendaDict.GetValueOrDefault(vid);
            var nov      = novedadesDict.GetValueOrDefault(vid);
            var agendado = agenda?.TotalAgendado ?? 0;
            var cumplimiento = agendado > 0
                ? Math.Round((double)(agenda?.TotalCompletados ?? 0) / agendado * 100, 2)
                : 0;
            var nombre = visita?.NombreCompleto
                ?? missingNames.GetValueOrDefault(vid)
                ?? vid;

            return new VisitadorEficienciaDto(
                VisitadorId:                 vid,
                NombreCompleto:              nombre,
                VisitasCompletadas:          visita?.VisitasCompletadas ?? 0,
                VisitasAgendadas:            agendado,
                PorcentajeCumplimiento:      cumplimiento,
                NovedadesRegistradas:        nov?.TotalNovedades ?? 0,
                NovedadesResueltas:          nov?.NovedadesResueltas ?? 0,
                TiempoPromedioVisitaMinutos: Math.Round(visita?.TiempoPromedioMin ?? 0, 1)
            );
        }).OrderByDescending(x => x.PorcentajeCumplimiento)
          .ThenBy(x => x.NombreCompleto)
          .ToList();
    }

    public async Task<IEnumerable<HeatmapPuntoDto>> GetHeatmapPuntosAsync(
        DateTime desde, DateTime hasta,
        IReadOnlyCollection<string>? visitadorIds = null,
        CancellationToken ct = default)
    {
        var puntos = await ScopedVisitas(visitadorIds)
            .Where(v => v.TimestampInicio >= desde && v.TimestampInicio <= hasta)
            .GroupBy(v => v.PdvId)
            .Select(g => new
            {
                PdvId   = g.Key,
                Visitas = g.Count()
            })
            .ToListAsync(ct);

        // Novedades abiertas por PDV
        var novedadesAbiertas = await ScopedNovedades(visitadorIds)
            .Where(n =>
                n.Estado != NovedadStatus.Resuelta &&
                n.Estado != NovedadStatus.Cerrada)
            .GroupBy(n => n.PdvId)
            .Select(g => new { PdvId = g.Key, Abiertas = g.Count() })
            .ToDictionaryAsync(x => x.PdvId, x => x.Abiertas, ct);

        // Nombres de PDV
        var pdvIds = puntos.Select(p => p.PdvId).Distinct().ToList();
        var pdvs = await context.Pdvs
            .AsNoTracking()
            .Where(p => pdvIds.Contains(p.Id))
            .Select(p => new { p.Id, p.Nombre })
            .ToDictionaryAsync(p => p.Id, p => p.Nombre, ct);

        return puntos.Select(p => new HeatmapPuntoDto(
            NombrePdv:         pdvs.GetValueOrDefault(p.PdvId) ?? BuildPdvPlaceholder(p.PdvId),
            Latitud:           0,
            Longitud:          0,
            CantidadVisitas:   p.Visitas,
            NovedadesAbiertas: novedadesAbiertas.GetValueOrDefault(p.PdvId, 0)
        ));
    }

    public async Task<IEnumerable<AlertaDashboardDto>> GetAlertasActivasAsync(
        IReadOnlyCollection<string>? visitadorIds = null,
        CancellationToken ct = default)
    {
        var ahora = DateTime.UtcNow;

        var alertas = await ScopedNovedades(visitadorIds)
            .Where(n =>
                n.FechaSeguimiento < ahora &&
                n.Estado != NovedadStatus.Resuelta &&
                n.Estado != NovedadStatus.Cerrada)
            .OrderBy(n => n.FechaSeguimiento)
            .Take(50)
            .Select(n => new
            {
                n.Id,
                n.Titulo,
                n.Categoria,
                n.Prioridad,
                n.FechaSeguimiento,
                n.PdvId,
                ResponsableSolucionId = n.ResponsableSolucionId
            })
            .ToListAsync(ct);

        // Nombres de responsables
        var responsableIds = alertas.Select(a => a.ResponsableSolucionId).Distinct().ToList();
        var responsables   = await context.Usuarios
            .AsNoTracking()
            .Where(u => responsableIds.Contains(u.Id))
            .Select(u => new { u.Id, Nombre = u.Nombre + " " + u.Apellido })
            .ToDictionaryAsync(u => u.Id, u => u.Nombre, ct);

        // Nombres de PDV
        var pdvIds = alertas.Select(a => a.PdvId).Distinct().ToList();
        var pdvs = await context.Pdvs
            .AsNoTracking()
            .Where(p => pdvIds.Contains(p.Id))
            .Select(p => new { p.Id, p.Nombre })
            .ToDictionaryAsync(p => p.Id, p => p.Nombre, ct);

        return alertas.Select(a => new AlertaDashboardDto(
            NovedadId:         a.Id,
            Titulo:            a.Titulo,
            Categoria:         a.Categoria,
            Prioridad:         a.Prioridad,
            FechaSeguimiento:  a.FechaSeguimiento,
            DiasVencida:       (int)(ahora - a.FechaSeguimiento).TotalDays,
            NombrePdv:         pdvs.GetValueOrDefault(a.PdvId) ?? BuildPdvPlaceholder(a.PdvId),
            ResponsableNombre: responsables.GetValueOrDefault(a.ResponsableSolucionId, "Sin asignar")
        ));
    }

    public async Task<IEnumerable<NovedadesTimelineDto>> GetNovedadesTimelineAsync(
        DateTime desde, DateTime hasta,
        IReadOnlyCollection<string>? visitadorIds = null,
        CancellationToken ct = default)
    {
        var novedades = await ScopedNovedades(visitadorIds)
            .Where(n => n.CreatedAt >= desde && n.CreatedAt <= hasta)
            .Select(n => new
            {
                Fecha  = n.CreatedAt.Date,
                Estado = n.Estado
            })
            .ToListAsync(ct);

        var timeline = novedades
            .GroupBy(n => n.Fecha)
            .Select(g => new NovedadesTimelineDto(
                Fecha:      g.Key,
                Abiertas:   g.Count(n => n.Estado == NovedadStatus.Abierta || n.Estado == NovedadStatus.Reabierta),
                EnProgreso: g.Count(n => n.Estado == NovedadStatus.EnProgreso),
                Resueltas:  g.Count(n => n.Estado == NovedadStatus.Resuelta),
                Cerradas:   g.Count(n => n.Estado == NovedadStatus.Cerrada)
            ))
            .OrderBy(t => t.Fecha);

        return timeline;
    }
}
