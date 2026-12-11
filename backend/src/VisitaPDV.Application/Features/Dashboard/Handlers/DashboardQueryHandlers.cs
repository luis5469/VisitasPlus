using MediatR;
using VisitaPDV.Application.Common.Interfaces;
using VisitaPDV.Application.Features.Dashboard.Dtos;
using VisitaPDV.Application.Features.Dashboard.Queries;

namespace VisitaPDV.Application.Features.Dashboard.Handlers;

public sealed class GetDashboardResumenQueryHandler(
    IDashboardRepository dashboardRepo,
    ICacheService cache,
    ICurrentUserService currentUser)
    : IRequestHandler<GetDashboardResumenQuery, DashboardResumenDto>
{
    private static readonly TimeSpan CacheExpiry = TimeSpan.FromSeconds(15);

    public async Task<DashboardResumenDto> Handle(
        GetDashboardResumenQuery request, CancellationToken cancellationToken)
    {
        var desde = DateTime.SpecifyKind(request.Desde ?? DateTime.UtcNow.AddDays(-30), DateTimeKind.Utc);
        var hasta = DateTime.SpecifyKind(request.Hasta ?? DateTime.UtcNow, DateTimeKind.Utc);

        var scopeRole = string.IsNullOrWhiteSpace(currentUser.Role) ? "Unknown" : currentUser.Role;
        var scopeUser = string.IsNullOrWhiteSpace(currentUser.UserId) ? "anon" : currentUser.UserId;
        var cacheKey  = $"dashboard:resumen:{scopeRole}:{scopeUser}:{desde:yyyyMMdd}:{hasta:yyyyMMdd}";
        var cached    = await cache.GetAsync<DashboardResumenDto>(cacheKey, cancellationToken);
        if (cached is not null)
            return cached;

        var scopeIds   = await dashboardRepo.ResolveScopeUserIdsAsync(currentUser.UserId, currentUser.Role, cancellationToken);
        var kpis       = await dashboardRepo.GetKpisAsync(desde, hasta, scopeIds, cancellationToken);
        var categorias = await dashboardRepo.GetIncidenciasPorCategoriaAsync(desde, hasta, scopeIds, cancellationToken);
        var eficiencia = await dashboardRepo.GetEficienciaPorVisitadorAsync(desde, hasta, scopeIds, cancellationToken);
        var heatmap    = await dashboardRepo.GetHeatmapPuntosAsync(desde, hasta, scopeIds, cancellationToken);
        var alertas    = await dashboardRepo.GetAlertasActivasAsync(scopeIds, cancellationToken);
        var timeline   = await dashboardRepo.GetNovedadesTimelineAsync(desde, hasta, scopeIds, cancellationToken);

        var resultado = new DashboardResumenDto(
            Desde:                   desde,
            Hasta:                   hasta,
            Kpis:                    kpis,
            IncidenciasPorCategoria: categorias,
            EficienciaPorVisitador:  eficiencia,
            Heatmap:                 heatmap,
            AlertasActivas:          alertas,
            Timeline:                timeline
        );

        await cache.SetAsync(cacheKey, resultado, CacheExpiry, cancellationToken);
        return resultado;
    }
}

public sealed class ExportDashboardQueryHandler(
    IDashboardRepository dashboardRepo,
    IExportService exportService,
    ICurrentUserService currentUser)
    : IRequestHandler<ExportDashboardQuery, ExportResultDto>
{
    public async Task<ExportResultDto> Handle(
        ExportDashboardQuery request, CancellationToken cancellationToken)
    {
        var desde = DateTime.SpecifyKind(request.Desde ?? DateTime.UtcNow.AddDays(-30), DateTimeKind.Utc);
        var hasta = DateTime.SpecifyKind(request.Hasta ?? DateTime.UtcNow, DateTimeKind.Utc);

        var scopeIds   = await dashboardRepo.ResolveScopeUserIdsAsync(currentUser.UserId, currentUser.Role, cancellationToken);
        var kpis       = await dashboardRepo.GetKpisAsync(desde, hasta, scopeIds, cancellationToken);
        var categorias = await dashboardRepo.GetIncidenciasPorCategoriaAsync(desde, hasta, scopeIds, cancellationToken);
        var eficiencia = await dashboardRepo.GetEficienciaPorVisitadorAsync(desde, hasta, scopeIds, cancellationToken);
        var heatmap    = await dashboardRepo.GetHeatmapPuntosAsync(desde, hasta, scopeIds, cancellationToken);
        var alertas    = await dashboardRepo.GetAlertasActivasAsync(scopeIds, cancellationToken);
        var timeline   = await dashboardRepo.GetNovedadesTimelineAsync(desde, hasta, scopeIds, cancellationToken);

        var data = new DashboardResumenDto(
            Desde:                   desde,
            Hasta:                   hasta,
            Kpis:                    kpis,
            IncidenciasPorCategoria: categorias,
            EficienciaPorVisitador:  eficiencia,
            Heatmap:                 heatmap,
            AlertasActivas:          alertas,
            Timeline:                timeline
        );

        return request.Formato.ToLowerInvariant() switch
        {
            "excel" => await exportService.ExportDashboardToExcelAsync(data, cancellationToken),
            _       => await exportService.ExportDashboardToPdfAsync(data, cancellationToken)
        };
    }
}
