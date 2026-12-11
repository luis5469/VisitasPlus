import 'dart:async';
import 'package:hive/hive.dart';
import 'package:injectable/injectable.dart';
import 'package:uuid/uuid.dart';
import '../network/api_client.dart';
import '../constants/api_constants.dart';
import 'package:visitapdv_app/core/services/connectivity_service.dart';
import '../../data/local/models/novedad_hive_model.dart';
import '../../data/local/models/sync_queue_item.dart';
import '../../data/local/models/visita_hive_model.dart';

@lazySingleton
class SyncService {
  final ApiClient _apiClient;
  final ConnectivityService _connectivity;

  static const _boxName = 'sync_queue';
  static const _visitasBoxName = 'visitas';
  static const _novedadesBoxName = 'novedades';
  static const _maxRetries = 5;

  late Box<SyncQueueItem> _box;
  StreamSubscription<bool>? _connectivitySub;
  final _syncCompletedController = StreamController<int>.broadcast();
  bool _syncing = false;

  Stream<int> get onSyncCompleted => _syncCompletedController.stream;

  SyncService(this._apiClient, this._connectivity);

  @PostConstruct(preResolve: true)
  Future<void> init() async {
    if (Hive.isBoxOpen(_boxName)) {
      _box = Hive.box<SyncQueueItem>(_boxName);
    } else {
      _box = await Hive.openBox<SyncQueueItem>(_boxName);
    }
    // Auto-sync cuando vuelve la conexión
    _connectivitySub = _connectivity.onConnectivityChanged.listen((isOnline) {
      if (isOnline) syncAll(resetRetries: true);
    });
    // Sync inicial si hay conexión
    if (_connectivity.isOnline) syncAll();
  }

  /// Encola una operación para sincronizar después.
  Future<void> enqueue(String operationType, Map<String, dynamic> payload) async {
    final item = SyncQueueItem()
      ..id            = const Uuid().v4()
      ..operationType = operationType
      ..payload       = Map<String, dynamic>.from(payload)
      ..createdAt     = DateTime.now()
      ..retryCount    = 0;
    await _box.put(item.id, item);

    if (_connectivity.isOnline) {
      unawaited(syncAll());
    }
  }

  /// Procesa toda la cola pendiente.
  /// Retorna cuántas operaciones se sincronizaron exitosamente en esta corrida.
  Future<int> syncAll({bool resetRetries = false}) async {
    if (_syncing || _box.isEmpty || !_connectivity.isOnline) return 0;
    _syncing = true;
    var syncedCount = 0;

    try {
      final items = _box.values.toList()
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

      for (final item in items) {
        if (resetRetries && item.retryCount >= _maxRetries) {
          item.retryCount = 0;
          await item.save();
        }
        if (item.retryCount >= _maxRetries) continue;
        final ok = await _processItem(item);
        if (ok) syncedCount++;
      }
    } finally {
      _syncing = false;
    }

    if (syncedCount > 0) {
      _syncCompletedController.add(syncedCount);
    }
    return syncedCount;
  }

  Future<bool> _processItem(SyncQueueItem item) async {
    try {
      final payload = Map<String, dynamic>.from(item.payload);
      final localId = payload.remove('localId') as String?;

      switch (item.operationType) {
        case 'iniciarVisita':
          await _apiClient.dio.post(ApiConstants.iniciarVisita, data: payload);
          await _marcarVisitaSincronizada(localId);
        case 'finalizarVisita':
          await _apiClient.dio.post(ApiConstants.finalizarVisita, data: payload);
          await _marcarVisitaSincronizada(localId);
        case 'crear_novedad':
          await _apiClient.dio.post(ApiConstants.novedades, data: payload);
          await _eliminarNovedadTemporal(localId);
        case 'actualizar_novedad':
          final novedadId = payload.remove('novedadId') as String?;
          if (novedadId == null || novedadId.isEmpty) {
            await item.delete();
            return false;
          }
          await _apiClient.dio.put('${ApiConstants.novedades}/$novedadId', data: payload);
        case 'cambiar_estado_novedad':
          final novedadId = payload.remove('novedadId') as String?;
          if (novedadId == null || novedadId.isEmpty) {
            await item.delete();
            return false;
          }
          await _apiClient.dio.patch('${ApiConstants.novedades}/$novedadId/estado', data: payload);
        default:
          // Nunca eliminar silenciosamente operaciones desconocidas
          return false;
      }

      await item.delete();
      return true;
    } catch (_) {
      item.retryCount++;
      await item.save();
      return false;
    }
  }

  Future<void> _marcarVisitaSincronizada(String? localId) async {
    if (localId == null) return;
    if (!Hive.isBoxOpen(_visitasBoxName)) return;
    final box = Hive.box<VisitaHiveModel>(_visitasBoxName);
    final visita = box.get(localId);
    if (visita != null) {
      visita.sincronizado = true;
      await visita.save();
    }
  }

  Future<void> _eliminarNovedadTemporal(String? localId) async {
    if (localId == null) return;
    if (!Hive.isBoxOpen(_novedadesBoxName)) return;
    final box = Hive.box<NovedadHiveModel>(_novedadesBoxName);
    await box.delete(localId);
  }

  int get pendingCount => _box.values.length;

  List<SyncQueueItem> get pendingItems => _box.values.toList()
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  void dispose() {
    _connectivitySub?.cancel();
    _syncCompletedController.close();
  }
}
