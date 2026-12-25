import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/recipe.dart';
import 'package:fl_clash/core/api/channels/ffi_channel.dart';
import 'package:fl_clash/core/api/dto.dart';
import 'package:fl_clash/core/api/errors.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// Runs one compose request and answers its JSON, or null when the Core
/// library or executable could not be reached at all.
typedef ComposeRunner = Future<String?> Function(String request);

/// The profile a recipe makes, made by the app: the Core no longer takes
/// recipes, so the same library makes the file here and the apply then
/// carries it whole. A recipe that makes nothing throws the rejection the
/// Core's preview used to answer, stage code and all.
final class HostCompose {
  final ComposeRunner _run;

  const HostCompose([this._run = _runCompose]);

  @visibleForTesting
  const HostCompose.withRunner(this._run);

  Future<ProfilePreview> preview(
    Recipe recipe, {
    bool document = false,
    String? output,
  }) async {
    final request = jsonEncode({
      'home': await appPath.homeDirPath,
      'recipe': recipe.toJson(),
      'output': ?output,
      if (document) 'document': true,
    });
    final answer = await _run(request);
    final decoded = answer == null ? null : jsonDecode(answer);
    if (decoded is! Map<String, dynamic>) {
      throw const CoreMethodException(
        code: 'core_unavailable',
        message: 'the Core library did not answer compose',
      );
    }
    if (decoded['ok'] != true) {
      final stage = decoded['stage'] as String? ?? 'compose_load';
      final message = decoded['message'] as String? ?? 'compose failed';
      throw CoreMethodException(
        code: stage,
        message: message,
        details: {
          'kind': 'rejected',
          'reason': stage,
          'issues': [
            {
              'path': decoded['path'],
              'line': decoded['line'],
              'message': message,
            },
          ],
        },
      );
    }
    return ProfilePreview.fromJson(decoded);
  }
}

Future<String?> _runCompose(String request) {
  if (system.isAndroid) {
    // A script runs here; keep it off the UI isolate.
    return Isolate.run(
      () => NativeConcordLibrary.open().compose(request),
    );
  }
  return _runDesktopCompose(request);
}

Future<String?> _runDesktopCompose(String request) async {
  final process = await Process.start(appPath.corePath, ['compose']);
  process.stdin.write(request);
  await process.stdin.close();
  final answer = await process.stdout.transform(utf8.decoder).join();
  final errors = await process.stderr.transform(utf8.decoder).join();
  if (await process.exitCode != 0) {
    commonPrint.log(
      'compose failed: $errors',
      logLevel: LogLevel.warning,
    );
    return null;
  }
  return answer;
}
