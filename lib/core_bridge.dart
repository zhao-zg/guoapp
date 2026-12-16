import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'app_language.dart';
import 'models.dart';
import 'reading_models.dart';
import 'source_verify.dart';
import 'danmaku_models.dart';
import 'background_downloads.dart';
import 'local_store.dart';
import 'ranking_models.dart';
import 'cover_decoder.dart';
import 'catalog_updates.dart';
import 'download_collections.dart';
import 'resource_settings.dart';
import 'diary_service.dart';
import 'app_update.dart';
import 'source_account.dart';
import 'slider_captcha_solver.dart';
import 'source_modules.dart';
import 'web_verify.dart';
import 'core/contracts/bridge_actions.dart';

part 'core/bridge/native_bindings.dart';
part 'core/bridge/native_workers.dart';
part 'core/bridge/bridge_types.dart';
part 'core/contracts/app_repository.dart';
part 'core/bridge/native_repository_base.dart';
part 'core/bridge/native_repository_settings.dart';
part 'core/bridge/native_repository_playback.dart';
part 'core/bridge/native_repository_cast.dart';
part 'core/bridge/native_repository_catalog.dart';
part 'core/bridge/native_repository_cover.dart';
part 'core/bridge/native_repository_reading.dart';
part 'core/bridge/native_repository_modules.dart';
part 'core/bridge/native_repository_web_verify.dart';
part 'core/bridge/native_repository_live.dart';
part 'core/bridge/native_repository_downloads.dart';
part 'core/bridge/native_repository_source_account.dart';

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
