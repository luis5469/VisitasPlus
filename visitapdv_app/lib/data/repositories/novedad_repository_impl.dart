import 'dart:io';

import 'package:injectable/injectable.dart';
import 'package:uuid/uuid.dart';

import '../../core/error/failures.dart';
import 'package:visitapdv_app/core/services/connectivity_service.dart';
import '../../core/services/imagen_offline_queue.dart';
import 'package:visitapdv_app/core/services/sync_service.dart';
import '../../data/datasources/novedad_local_datasource.dart';
import '../../data/datasources/novedad_remote_datasource.dart';
import '../../data/local/models/novedad_hive_model.dart';
import '../../domain/entities/novedad_entity.dart';
import '../../domain/repositories/novedad_repository.dart';

@LazySingleton(as: NovedadRepository)
class NovedadRepositoryImpl implements NovedadRepository {
  final NovedadRemoteDataSource _remote;
  final NovedadLocalDataSource _local;
  final ConnectivityService _connectivity;
  final SyncService _sync;
  final ImagenOfflineQueue _imagenQueue;
  final _uuid = const Uuid();

  NovedadRepositoryImpl(
      this._remote, this._local, this._connectivity, this._sync, this._imagenQueue);

  List<NovedadEntity> _mergeWithPending(
    List<NovedadEntity> remoteItems,
    List<NovedadEntity> pendingLocal, {
    String? estado,
    String? categoria,
    String? pdvId,
    String? visitaId,
  }) {
    final filteredPending = pendingLocal.where((n) {
      if (estado != null && n.estado.toLowerCase() != estado.toLowerCase()) return false;
      if (categoria != null && n.categoria.toLowerCase() != categoria.toLowerCase()) return false;
      if (pdvId != null && n.pdvId != pdvId) return false;
      if (visitaId != null && n.visitaId != visitaId) return false;
      return true;
    }).toList();

    final remoteIds = remoteItems.map((e) => e.id).toSet();
    final merged = [
      ...filteredPending.where((p) => !remoteIds.contains(p.id)),
      ...remoteItems,
    ];
    merged.sort((a, b) => b.creadoEn.compareTo(a.creadoEn));
    return merged;
  }

  @override
  Future<(List<NovedadEntity>, Failure?)> getNovedades({
    String? estado,
    String? categoria,
    String? pdvId,
  }) async {
    if (!_connectivity.isOnline) {
      return (await _local.getNovedades(), null);
    }

    // Intentar subir cualquier operación pendiente antes de consultar
    if (_sync.pendingCount > 0) {
      await _sync.syncAll();
    }

    final (data, err) = await _remote.getNovedades(
        estado: estado, categoria: categoria, pdvId: pdvId);
    final pendingLocal = await _local.getPendientesSincronizacion();

    if (err == null) {
      await _local.cacheNovedades(data);
      final merged = _mergeWithPending(
        data,
        pendingLocal,
        estado: estado,
        categoria: categoria,
        pdvId: pdvId,
      );
      return (merged, null);
    }
    if (err is NetworkFailure) {
      return (await _local.getNovedades(), null);
    }
    return (await _local.getNovedades(), err);
  }

  @override
  Future<(NovedadEntity?, Failure?)> getNovedadById(String id) async {
    if (id.startsWith('offline_') || !_connectivity.isOnline) {
      return (await _local.getNovedadById(id), null);
    }
    final (data, err) = await _remote.getNovedadById(id);
    if (err is NetworkFailure) {
      return (await _local.getNovedadById(id), null);
    }
    return (data, err);
  }

  @override
  Future<(List<NovedadEntity>, Failure?)> getByVisita(String visitaId) async {
    if (!_connectivity.isOnline) {
      return (await _local.getByVisita(visitaId), null);
    }

    if (_sync.pendingCount > 0) {
      await _sync.syncAll();
    }

    final (data, err) = await _remote.getByVisita(visitaId);
    final pendingLocal = await _local.getPendientesSincronizacion();

    if (err == null) {
      final merged = _mergeWithPending(data, pendingLocal, visitaId: visitaId);
      return (merged, null);
    }
    if (err is NetworkFailure) {
      return (await _local.getByVisita(visitaId), null);
    }
    return (data, err);
  }

  @override
  Future<(List<NovedadEntity>, Failure?)> getMisNovedades() async {
    if (!_connectivity.isOnline) {
      return (await _local.getNovedades(), null);
    }
    return _remote.getMisNovedades();
  }

  Future<NovedadEntity> _guardarYEncolarNovedadOffline({
    required String visitaId,
    required String pdvId,
    required String titulo,
    required String descripcion,
    required String categoria,
    required String prioridad,
    required String responsableSolucionId,
    required String responsableSeguimientoId,
    required DateTime fechaSeguimiento,
  }) async {
    final localId = 'offline_${_uuid.v4().substring(0, 8)}';
    final localEntity = NovedadEntity(
      id: localId,
      visitaId: visitaId,
      pdvId: pdvId,
      titulo: titulo,
      descripcion: descripcion,
      categoria: categoria,
      prioridad: prioridad,
      estado: 'Abierta',
      responsableSolucionId: responsableSolucionId,
      responsableSeguimientoId: responsableSeguimientoId,
      fechaSeguimiento: fechaSeguimiento,
      sincronizado: false,
      creadoEn: DateTime.now(),
    );

    await _local.saveNovedad(localEntity);
    await _sync.enqueue('crear_novedad', {
      'localId': localId,
      'visitaId': visitaId,
      'pdvId': pdvId,
      'titulo': titulo,
      'descripcion': descripcion,
      'categoria': categoria,
      'prioridad': prioridad,
      'responsableSolucionId': responsableSolucionId,
      'responsableSeguimientoId': responsableSeguimientoId,
      'fechaSeguimiento': fechaSeguimiento.toUtc().toIso8601String(),
    });
    return localEntity;
  }

  @override
  Future<(NovedadEntity?, Failure?)> crearNovedad({
    required String visitaId,
    required String pdvId,
    required String titulo,
    required String descripcion,
    required String categoria,
    required String prioridad,
    required String responsableSolucionId,
    required String responsableSeguimientoId,
    required DateTime fechaSeguimiento,
  }) async {
    if (!_connectivity.isOnline) {
      final localEntity = await _guardarYEncolarNovedadOffline(
        visitaId: visitaId,
        pdvId: pdvId,
        titulo: titulo,
        descripcion: descripcion,
        categoria: categoria,
        prioridad: prioridad,
        responsableSolucionId: responsableSolucionId,
        responsableSeguimientoId: responsableSeguimientoId,
        fechaSeguimiento: fechaSeguimiento,
      );
      return (localEntity, const NetworkFailure());
    }

    final (data, err) = await _remote.crearNovedad(
      visitaId: visitaId,
      pdvId: pdvId,
      titulo: titulo,
      descripcion: descripcion,
      categoria: categoria,
      prioridad: prioridad,
      responsableSolucionId: responsableSolucionId,
      responsableSeguimientoId: responsableSeguimientoId,
      fechaSeguimiento: fechaSeguimiento,
    );

    if (err is NetworkFailure) {
      // Si hubo timeout o corte momentáneo, guardar realmente offline para no perder datos
      final localEntity = await _guardarYEncolarNovedadOffline(
        visitaId: visitaId,
        pdvId: pdvId,
        titulo: titulo,
        descripcion: descripcion,
        categoria: categoria,
        prioridad: prioridad,
        responsableSolucionId: responsableSolucionId,
        responsableSeguimientoId: responsableSeguimientoId,
        fechaSeguimiento: fechaSeguimiento,
      );
      return (localEntity, const NetworkFailure());
    }

    if (err == null && data != null) {
      await _local.saveNovedad(data);
    }
    return (data, err);
  }

  @override
  Future<(NovedadEntity?, Failure?)> actualizarNovedad({
    required String novedadId,
    required String titulo,
    required String descripcion,
    required String categoria,
    required String prioridad,
    required String responsableSolucionId,
    required String responsableSeguimientoId,
    required DateTime fechaSeguimiento,
  }) async {
    if (novedadId.startsWith('offline_')) {
      return (
        null,
        const ValidationFailure(
            'Sincroniza primero esta novedad pendiente antes de editarla.'),
      );
    }
    if (!_connectivity.isOnline) {
      return (
        null,
        const NetworkFailure(
            'Se requiere conexión a internet para editar la novedad.'),
      );
    }

    final (data, err) = await _remote.actualizarNovedad(
      novedadId: novedadId,
      titulo: titulo,
      descripcion: descripcion,
      categoria: categoria,
      prioridad: prioridad,
      responsableSolucionId: responsableSolucionId,
      responsableSeguimientoId: responsableSeguimientoId,
      fechaSeguimiento: fechaSeguimiento,
    );
    if (err == null && data != null) {
      await _local.saveNovedad(data);
    }
    return (data, err);
  }

  @override
  Future<(NovedadEntity?, Failure?)> cambiarEstado({
    required String novedadId,
    required String nuevoEstado,
    required String comentario,
  }) async {
    if (!_connectivity.isOnline) {
      await _sync.enqueue('cambiar_estado_novedad', {
        'novedadId': novedadId,
        'nuevoEstado': nuevoEstado,
        'comentario': comentario,
      });
      return (null, const NetworkFailure());
    }
    return _remote.cambiarEstado(
        novedadId: novedadId, nuevoEstado: nuevoEstado, comentario: comentario);
  }

  @override
  Future<Failure?> subirImagen({
    required String novedadId,
    required File archivo,
    required String nombreArchivo,
    double? latitud,
    double? longitud,
  }) async {
    if (!_connectivity.isOnline) {
      final hive = NovedadImagenHiveModel()
        ..id = DateTime.now().millisecondsSinceEpoch.toString()
        ..novedadId = novedadId
        ..rutaLocal = archivo.path
        ..nombreArchivo = nombreArchivo
        ..tamanoBytes = await archivo.length()
        ..latitud = latitud
        ..longitud = longitud
        ..timestampCaptura = DateTime.now()
        ..marcaAguaAplicada = true
        ..subida = false;
      await _imagenQueue.encolar(hive);
      return const NetworkFailure();
    }
    return _remote.subirImagen(
        novedadId: novedadId,
        archivo: archivo,
        nombreArchivo: nombreArchivo,
        latitud: latitud,
        longitud: longitud);
  }
}
