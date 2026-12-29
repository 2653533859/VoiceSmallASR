import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:vsasr_app/src/asr/asr_config.dart';
import 'package:vsasr_app/src/diagnostics/telemetry.dart';
import 'package:vsasr_app/src/settings/app_settings.dart';
import 'package:vsasr_app/src/ui/app.dart';
import 'package:vsasr_app/src/video/android_software_output.dart';

const MethodChannel _filePickerChannel = MethodChannel(
  'miguelruivo.flutter.plugins.filepicker',
);

Future<void> _prepareFilePickerForPersonalMacOS() async {
  if (!Platform.isMacOS) return;
  try {
    // 个人使用包采用 ad-hoc 签名而不是沙盒签名，跳过 file_picker 的
    // App Store entitlements 预检查；文件访问仍由 macOS 原生窗口控制。
    await _filePickerChannel.invokeMethod<void>('skipEntitlementsChecks');
  } on Object {
    // 插件不可用时不阻断应用启动，后续调用仍由 file_picker 自己处理。
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isMacOS) {
    const MethodChannel('vsasr/termination').setMethodCallHandler((call) async {
      if (call.method != 'requestExit') throw MissingPluginException();
      return await WidgetsBinding.instance.handleRequestAppExit() ==
          AppExitResponse.exit;
    });
  }
  MediaKit.ensureInitialized();
  if (Platform.isAndroid) await AndroidSoftwareOutput.prepare();
  await _prepareFilePickerForPersonalMacOS();
  final AppSettingsRepository settings = AppSettingsRepository();
  AsrConfig config = AsrConfig();
  bool offlineMode = false;
  try {
    config = await settings.loadConfig(fallback: config);
    offlineMode = await settings.loadOfflineMode();
  } on Object {
    // 偏好存储不可用时仍以默认配置启动，设置页会继续提供重试机会。
  }
  String? appVersion;
  try {
    final info = await PackageInfo.fromPlatform().timeout(
      const Duration(seconds: 2),
    );
    final version = info.version.trim();
    final build = info.buildNumber.trim();
    appVersion = version.isEmpty || build.isEmpty || version.contains('+')
        ? version
        : '$version+$build';
  } on Object {
    // 拿不到版本就留空，设置页显示「未知」，不影响检查更新的其它环节。
  }
  // 遥测默认关闭：设置不可用时 configure 会把它置成空操作，这里无条件调用。
  TelemetrySettings telemetrySettings = const TelemetrySettings();
  try {
    telemetrySettings = await TelemetrySettingsStore(
      preferences: settings.preferences,
    ).load();
  } on Object {
    // 读不到就当关闭。
  }
  telemetry.configure(
    settings: telemetrySettings,
    appVersion: appVersion ?? '',
    platform: Platform.operatingSystem,
  );
  installTelemetryErrorHandlers();
  unawaited(telemetry.capture('app_started'));

  runApp(
    VsasrApp(
      initialConfig: config,
      initialOfflineMode: offlineMode,
      settings: settings,
      appVersion: appVersion,
    ),
  );
}
