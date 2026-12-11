import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:get_it/get_it.dart';
import 'package:injectable/injectable.dart';
import '../../core/services/camera_service.dart';
import '../../core/services/imagen_offline_queue.dart';
import '../../data/datasources/dashboard_remote_datasource.dart';
import '../../data/datasources/novedad_local_datasource.dart';
import '../../data/datasources/novedad_remote_datasource.dart';
import '../../data/repositories/dashboard_repository_impl.dart';
import '../../data/repositories/novedad_repository_impl.dart';
import '../../domain/repositories/dashboard_repository.dart';
import '../../domain/repositories/novedad_repository.dart';
import '../../presentation/dashboard/bloc/dashboard_bloc.dart';
import '../../presentation/novedades/bloc/novedad_bloc.dart';
import 'injection.config.dart';

final getIt = GetIt.instance;

@InjectableInit()
Future<void> configureDependencies() async {
  // Registros manuales de dependencias externas (sin @injectable)
  getIt.registerLazySingleton<FlutterSecureStorage>(
    () => const FlutterSecureStorage(
      aOptions: AndroidOptions(encryptedSharedPreferences: true),
    ),
  );
  getIt.registerLazySingleton<DeviceInfoPlugin>(() => DeviceInfoPlugin());

  await getIt.init();

  // Registros manuales temporales para novedades mientras injection.config.dart
  // no refleje las clases agregadas recientemente.
  if (!getIt.isRegistered<NovedadLocalDataSource>()) {
    final localDs = NovedadLocalDataSource();
    await localDs.init();
    getIt.registerLazySingleton<NovedadLocalDataSource>(() => localDs);
  }

  if (!getIt.isRegistered<NovedadRemoteDataSource>()) {
    getIt.registerLazySingleton<NovedadRemoteDataSource>(
      () => NovedadRemoteDataSource(getIt()),
    );
  }

  if (!getIt.isRegistered<CameraService>()) {
    getIt.registerLazySingleton<CameraService>(() => CameraService());
  }

  if (!getIt.isRegistered<ImagenOfflineQueue>()) {
    final imgQueue = ImagenOfflineQueue(getIt());
    await imgQueue.init();
    getIt.registerLazySingleton<ImagenOfflineQueue>(() => imgQueue);
  }

  if (!getIt.isRegistered<NovedadRepository>()) {
    getIt.registerLazySingleton<NovedadRepository>(
      () => NovedadRepositoryImpl(
        getIt(),
        getIt(),
        getIt(),
        getIt(),
        getIt(),
      ),
    );
  }

  if (!getIt.isRegistered<NovedadBloc>()) {
    getIt.registerFactory<NovedadBloc>(
      () => NovedadBloc(getIt(), getIt(), getIt()),
    );
  }

  if (!getIt.isRegistered<DashboardRemoteDataSource>()) {
    getIt.registerLazySingleton<DashboardRemoteDataSource>(
      () => DashboardRemoteDataSourceImpl(getIt()),
    );
  }

  if (!getIt.isRegistered<DashboardRepository>()) {
    getIt.registerLazySingleton<DashboardRepository>(
      () => DashboardRepositoryImpl(getIt()),
    );
  }

  if (!getIt.isRegistered<DashboardBloc>()) {
    getIt.registerFactory<DashboardBloc>(
      () => DashboardBloc(getIt()),
    );
  }
}
