using Microsoft.EntityFrameworkCore;
using VisitaPDV.Domain.Entities;
using VisitaPDV.Domain.Enums;
using VisitaPDV.Domain.Interfaces.Repositories;
using VisitaPDV.Infrastructure.Persistence;

namespace VisitaPDV.Infrastructure.Repositories;

public sealed class VisitaRepository(ApplicationDbContext context)
    : BaseRepository<Visita>(context), IVisitaRepository
{
    public async Task<Visita?> GetVisitaActivaAsync(string visitadorId, CancellationToken ct = default)
        => await DbSet.FirstOrDefaultAsync(
            v => v.VisitadorId == visitadorId && v.Estado == VisitStatus.EnCurso, ct);

    public async Task<IEnumerable<Visita>> GetByVisitadorAsync(string visitadorId, CancellationToken ct = default)
        => await DbSet.AsNoTracking()
                      .Include(v => v.Pdv)
                      .Where(v => v.VisitadorId == visitadorId)
                      .OrderByDescending(v => v.TimestampInicio)
                      .ToListAsync(ct);

    public async Task<IEnumerable<Visita>> GetByPdvAsync(string pdvId, CancellationToken ct = default)
        => await DbSet.AsNoTracking()
                      .Include(v => v.Visitador)
                      .Where(v => v.PdvId == pdvId)
                      .OrderByDescending(v => v.TimestampInicio)
                      .ToListAsync(ct);

    public async Task<Visita?> GetConDetallesAsync(string id, CancellationToken ct = default)
        => await DbSet.Include(v => v.Pdv)
                      .Include(v => v.Visitador)
                      .FirstOrDefaultAsync(v => v.Id == id, ct);

    public async Task<bool> CompletarAgendaAsociadaAsync(
        string visitadorId, string pdvId, DateTime fechaUtc, CancellationToken ct = default)
    {
        var inicioMes = new DateTime(fechaUtc.Year, fechaUtc.Month, 1, 0, 0, 0, DateTimeKind.Utc);
        var finMes    = inicioMes.AddMonths(1);

        var pendientes = await context.AgendaVisitas
            .Where(a =>
                !a.Completada &&
                a.VisitadorId == visitadorId &&
                a.PdvId == pdvId &&
                a.FechaPlaneada >= inicioMes &&
                a.FechaPlaneada < finMes)
            .OrderBy(a => a.FechaPlaneada)
            .ToListAsync(ct);

        if (pendientes.Count == 0)
            return false;

        // Priorizar la agenda cuya fecha planeada esté más cercana a la fecha de ejecución
        var objetivo = pendientes
            .OrderBy(a => Math.Abs((a.FechaPlaneada.Date - fechaUtc.Date).TotalDays))
            .First();

        objetivo.Completar();
        return true;
    }
}
