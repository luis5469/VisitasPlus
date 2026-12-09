using VisitaPDV.Application.Features.Dashboard.Dtos;

namespace VisitaPDV.Application.Common.Interfaces;

public interface IDashboardRepository
{
    /// <summary>
    /// Resuelve los IDs de usuario visibles para el usuario autenticado según su nivel/rol.
    /// Retorna <c>null</c> para alcance global (Administrador).
    /// </summary>
    Task<IReadOnlyCollection<string>?> ResolveScopeUserIdsAsync(
        string userId, string role, CancellationToken ct = default);

    Task<DashboardKpiDto> GetKpisAsync(
        DateTime desde, DateTime hasta,
        IReadOnlyCollection<string>? visitadorIds = null,
        CancellationToken ct = default);

    Task<IEnumerable<IncidenciaCategoriaDto>> GetIncidenciasPorCategoriaAsync(
        DateTime desde, DateTime hasta,
        IReadOnlyCollection<string>? visitadorIds = null,
        CancellationToken ct = default);

    Task<IEnumerable<VisitadorEficienciaDto>> GetEficienciaPorVisitadorAsync(
        DateTime desde, DateTime hasta,
        IReadOnlyCollection<string>? visitadorIds = null,
        CancellationToken ct = default);

    Task<IEnumerable<HeatmapPuntoDto>> GetHeatmapPuntosAsync(
        DateTime desde, DateTime hasta,
        IReadOnlyCollection<string>? visitadorIds = null,
        CancellationToken ct = default);

    Task<IEnumerable<AlertaDashboardDto>> GetAlertasActivasAsync(
        IReadOnlyCollection<string>? visitadorIds = null,
        CancellationToken ct = default);

    Task<IEnumerable<NovedadesTimelineDto>> GetNovedadesTimelineAsync(
        DateTime desde, DateTime hasta,
        IReadOnlyCollection<string>? visitadorIds = null,
        CancellationToken ct = default);
}
