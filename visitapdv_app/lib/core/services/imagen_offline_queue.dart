import 'dart:io';

import 'package:dio/dio.dart';
import 'package:hive/hive.dart';
import 'package:injectable/injectable.dart';
import 'package:uuid/uuid.dart';

import '../../data/datasources/novedad_remote_datasource.dart';
import '../../data/local/models/novedad_hive_model.dart';

/// Cola offline para subir imágenes de novedades cuando se recupera la conexión.
@lazySingleton
class ImagenOfflineQueue {
  static const _boxName = 'imagen_queue';
  final NovedadRemoteDataSource _remote;
  final _uuid = const Uuid();

  Box<NovedadImagenHiveModel>? _box;
  bool _sincronizando = false;

  ImagenOfflineQueue(this._remote);

  @PostConstruct(preResolve: true)
  Future<void> init() async {
    if (Hive.isBoxOpen(_boxName)) {
      _box = Hive.box<NovedadImagenHiveModel>(_boxName);
    } else {
      _box = await Hive.openBox<NovedadImagenHiveModel>(_boxName);
    }
  }

  Future<Box<NovedadImagenHiveModel>> _ensureBox() async {
    if (_box == null || !_box!.isOpen) {
      await init();
    }
    return _box!;
  }

  /// Encola una imagen pendiente de subida.
  Future<String> encolar(NovedadImagenHiveModel imagen) async {
    final box = await _ensureBox();
    final key = _uuid.v4();
    await box.put(key, imagen);
    return key;
  }

  /// Intenta subir todas las imágenes pendientes.
  Future<void> sincronizar() async {
    final box = await _ensureBox();
    if (_sincronizando || box.isEmpty) return;
    _sincronizando = true;

    try {
      for (final key in box.keys.toList()) {
        final imagen = box.get(key);
        if (imagen == null || imagen.subida) {
          await box.delete(key);
          continue;
        }
        await _subirImagen(box, key, imagen);
      }
    } finally {
      _sincronizando = false;
    }
  }

  Future<void> _subirImagen(
      Box<NovedadImagenHiveModel> box, dynamic key, NovedadImagenHiveModel imagen) async {
    try {
      final file = File(imagen.rutaLocal);
      if (!file.existsSync()) {
        await box.delete(key);
        return;
      }

      final err = await _remote.subirImagen(
        novedadId: imagen.novedadId,
        archivo: file,
        nombreArchivo: imagen.nombreArchivo,
        latitud: imagen.latitud,
        longitud: imagen.longitud,
      );
      if (err != null) {
        return;
      }

      imagen.subida = true;
      await imagen.save();
      await box.delete(key);
    } on DioException {
      // Mantener en cola para reintentar
    } catch (_) {
      // Mantener en cola si fue error temporal
    }
  }

  int get pendientes {
    if (_box == null || !_box!.isOpen) return 0;
    return _box!.values.where((i) => !i.subida).length;
  }
}
