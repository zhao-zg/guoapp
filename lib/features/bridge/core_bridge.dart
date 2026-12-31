import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import '../../core/app_language.dart';
import '../../core/native_messages.dart';
import '../../core/models.dart';
import '../../core/reading_models.dart';
import '../../ui/shared/source_verify.dart';
import '../../core/danmaku_models.dart';
import '../downloads/background_downloads.dart';
import '../storage/local_store.dart';
import '../../core/ranking_models.dart';
import '../catalog/cover_decoder.dart';
import '../catalog/catalog_updates.dart';
import '../downloads/download_collections.dart';
import '../settings/resource_settings.dart';
import '../../core/diary_service.dart';
import '../update/app_update.dart';
import '../update/app_update_download.dart';
import '../sources/source_account.dart';
import '../sources/slider_captcha_solver.dart';
import '../sources/source_modules.dart';
import '../sources/module_probe.dart';
import '../sources/module_updates.dart';
import '../sources/web_verify.dart';
import '../../core/contracts/bridge_actions.dart';

part 'native_bindings.dart';
part 'native_workers.dart';
part 'bridge_types.dart';
part 'app_repository.dart';
part 'native_repository_base.dart';
part 'native_repository_health.dart';
part 'native_repository_settings.dart';
part 'native_repository_playback.dart';
part 'native_repository_cast.dart';
part 'native_repository_catalog.dart';
part 'native_repository_cover.dart';
part 'native_repository_reading.dart';
part 'native_repository_modules.dart';
part 'native_repository_web_verify.dart';
part 'native_repository_live.dart';
part 'native_repository_downloads.dart';
part 'native_repository_source_account.dart';

class NativeRepository extends _NativeRepositoryBase
    with
        _SettingsRepository,
        _PlaybackRepository,
        _CastRepository,
        _CatalogRepository,
        _CoverRepository,
        _ReadingRepository,
        _ModulesRepository,
        _WebVerifyRepository,
        _LiveRepository,
        _DownloadsRepository,
        _SourceAccountRepository {
  NativeRepository({super.background = false, super.nativeRequest});
}
