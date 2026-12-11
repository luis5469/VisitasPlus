import 'package:hive/hive.dart';
import 'package:injectable/injectable.dart';

import '../../domain/entities/novedad_entity.dart';
import '../local/models/novedad_hive_model.dart';

@lazySingleton
class NovedadLocalDataSource {
  static const _boxName = 'novedades';

  Box<NovedadHiveModel>? _box;

  @PostConstruct(preResolve: true)
  Future<void> init() async {
    if (Hive.isBoxOpen(_boxName)) {
      _box = Hive.box<NovedadHiveModel>(_boxName);
    } else {
      _box = await Hive.openBox<NovedadHiveModel>(_boxName);
    }
  }

  Future<Box<NovedadHiveModel>> _ensureBox() async {
    if (_box == null || !_box!.isOpen) {
      await init();
    }
    return _box!;
  }

  Future<void> cacheNovedades(List<NovedadEntity> novedades) async {
    final box = await _ensureBox();
    // Conservar novedades offline pendientes y actualizar las sincronizadas del servidor
    final syncedKeys = box.keys.where((k) {
      final item = box.get(k);
      return item != null && !item.pendienteSincronizacion && item.sincronizado;
    }).toList();
    for (final k in syncedKeys) {
      await box.delete(k);
    }
    for (final n in novedades) {
      await box.put(n.id, _toHive(n));
    }
  }

  Future<void> saveNovedad(NovedadEntity novedad) async {
    final box = await _ensureBox();
    await box.put(novedad.id, _toHive(novedad));
  }

  Future<void> deleteNovedad(String id) async {
    final box = await _ensureBox();
    await box.delete(id);
  }

  Future<List<NovedadEntity>> getNovedades() async {
    final box = await _ensureBox();
    final list = box.values.map(_fromHive).toList();
    list.sort((a, b) => b.creadoEn.compareTo(a.creadoEn));
    return list;
  }

  Future<NovedadEntity?> getNovedadById(String id) async {
    final box = await _ensureBox();
    final h = box.get(id);
    return h != null ? _fromHive(h) : null;
  }

  Future<List<NovedadEntity>> getByVisita(String visitaId) async {
    final box = await _ensureBox();
    final list = box.values
        .where((n) => n.visitaId == visitaId)
        .map(_fromHive)
        .toList();
    list.sort((a, b) => b.creadoEn.compareTo(a.creadoEn));
    return list;
  }

  Future<List<NovedadEntity>> getPendientesSincronizacion() async {
    final box = await _ensureBox();
    final list = box.values
        .where((n) => n.pendienteSincronizacion || !n.sincronizado)
        .map(_fromHive)
        .toList();
    list.sort((a, b) => b.creadoEn.compareTo(a.creadoEn));
    return list;
  }

  // ─── MAPPERS ─────────────────────────────────────────────────────────────
  NovedadHiveModel _toHive(NovedadEntity n) => NovedadHiveModel()
    ..id = n.id
    ..visitaId = n.visitaId
    ..pdvId = n.pdvId
    ..titulo = n.titulo
    ..descripcion = n.descripcion
    ..categoria = n.categoria
    ..prioridad = n.prioridad
    ..estado = n.estado
    ..responsableSolucionId = n.responsableSolucionId
    ..responsableSeguimientoId = n.responsableSeguimientoId
    ..fechaSeguimiento = n.fechaSeguimiento
    ..sincronizado = n.sincronizado
    ..creadoEn = n.creadoEn
    ..pendienteSincronizacion = !n.sincronizado;

  NovedadEntity _fromHive(NovedadHiveModel h) => NovedadEntity(
        id: h.id,
        visitaId: h.visitaId,
        pdvId: h.pdvId,
        titulo: h.titulo,
        descripcion: h.descripcion,
        categoria: h.categoria,
        prioridad: h.prioridad,
        estado: h.estado,
        responsableSolucionId: h.responsableSolucionId,
        responsableSeguimientoId: h.responsableSeguimientoId,
        fechaSeguimiento: h.fechaSeguimiento,
        sincronizado: h.sincronizado,
        creadoEn: h.creadoEn,
      );
}
