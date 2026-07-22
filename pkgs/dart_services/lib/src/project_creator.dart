// Copyright (c) 2021, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert' show jsonDecode;
import 'dart:io';

import 'package:path/path.dart' as path;
import 'project_templates.dart';
import 'sdk.dart';
import 'utils.dart';

/// Describes a single font asset entry in a pubspec fonts section.
///
/// Each entry specifies the path to the font file and optionally a weight.
class FontAsset {
  final String asset;
  final int? weight;

  const FontAsset({required this.asset, this.weight});
}

typedef LogFunction = void Function(String);

class ProjectCreator {
  final Sdk _sdk;

  final String _templatesPath;

  /// The Dart language version to use.
  final String _dartLanguageVersion;

  final File _dependenciesFile;

  final LogFunction _log;

  ProjectCreator(
    this._sdk,
    this._templatesPath, {
    required String dartLanguageVersion,
    required File dependenciesFile,
    required LogFunction log,
  }) : _dartLanguageVersion = dartLanguageVersion,
       _dependenciesFile = dependenciesFile,
       _log = log;

  /// Builds a basic Dart project template directory, complete with `pubspec.yaml`
  /// and `analysis_options.yaml`.
  Future<void> buildDartProjectTemplate() async {
    final projectPath = path.join(_templatesPath, 'dart_project');
    final projectDirectory = Directory(projectPath);
    await projectDirectory.create(recursive: true);
    final dependencies = _dependencyVersions(supportedBasicDartPackages);
    File(path.join(projectPath, 'pubspec.yaml')).writeAsStringSync(
      createPubspec(
        includeFlutterWeb: false,
        dartLanguageVersion: _dartLanguageVersion,
        dependencies: dependencies,
      ),
    );

    final exitCode = await runFlutterPubGet(_sdk, projectPath, log: _log);
    if (exitCode != 0) {
      throw StateError('pub get failed ($exitCode)');
    }

    File(
      path.join(projectPath, 'analysis_options.yaml'),
    ).writeAsStringSync(_createAnalysisOptionsContents());
  }

  /// Builds a Flutter project template directory, complete with `pubspec.yaml`,
  /// `analysis_options.yaml`, `web/index.html`, and an `assets/` directory
  /// copied from the backend package's `assets/` directory.
  Future<void> buildFlutterProjectTemplate() async {
    final projectPath = path.join(_templatesPath, 'flutter_project');
    await Directory(projectPath).create(recursive: true);
    await Directory(path.join(projectPath, 'lib')).create();
    await Directory(path.join(projectPath, 'web')).create();
    await File(path.join(projectPath, 'web', 'index.html')).create();

    // Copy the entire assets/ directory from the backend package to the template.
    // This includes fonts/ and any other assets that should be bundled.
    final sourceAssets = Directory(path.join(
      Directory.current.path, 'assets',
    ));
    final targetAssets = Directory(path.join(projectPath, 'assets'));
    if (sourceAssets.existsSync()) {
      await _copyDirectory(sourceAssets, targetAssets);
    }

    final dependencies = _dependencyVersions({
      ...supportedBasicDartPackages,
      ...supportedFlutterPackages,
    });
    File(path.join(projectPath, 'pubspec.yaml')).writeAsStringSync(
      createPubspec(
        includeFlutterWeb: true,
        dartLanguageVersion: _dartLanguageVersion,
        dependencies: dependencies,
        gitDependencies: supportedGitPackages,
        assets: ['assets/'],
        fonts: {
          'Limestone Icons': [
            const FontAsset(asset: 'assets/fonts/Limestone_Icons.ttf'),
          ],
          'LG Smart UI': [
            const FontAsset(asset: 'assets/fonts/LG_Smart_UI-Regular.ttf'),
            const FontAsset(asset: 'assets/fonts/LG_Smart_UI-SemiBold.ttf', weight: 600),
          ],
          'LG Smart UI Light': [
            const FontAsset(asset: 'assets/fonts/LG_Smart_UI-Light.ttf', weight: 300),
          ],
          'LG Smart UI SemiBold': [
            const FontAsset(asset: 'assets/fonts/LG_Smart_UI-SemiBold.ttf'),
          ],
          'LG Smart UI Bold': [
            const FontAsset(asset: 'assets/fonts/LG_Smart_UI-Bold.ttf', weight: 700),
          ],
        },
      ),
    );

    final exitCode = await runFlutterPubGet(_sdk, projectPath, log: _log);
    if (exitCode != 0) {
      throw StateError('flutter pub get failed ($exitCode)');
    }

    // Working around Flutter 3.3's deprecation of generated_plugin_registrant.dart
    // Context: https://github.com/flutter/flutter/pull/106921

    final pluginRegistrant = File(
      path.join(
        projectPath,
        '.dart_tool',
        'dartpad',
        'web_plugin_registrant.dart',
      ),
    );
    if (pluginRegistrant.existsSync()) {
      Directory(path.join(projectPath, 'lib')).createSync();
      pluginRegistrant.copySync(
        path.join(projectPath, 'lib', 'generated_plugin_registrant.dart'),
      );
    }

    File(
      path.join(projectPath, 'analysis_options.yaml'),
    ).writeAsStringSync(_createAnalysisOptionsContents());
  }

  /// Recursively copies the contents of [source] directory into [target].
  Future<void> _copyDirectory(Directory source, Directory target) async {
    await target.create(recursive: true);
    await for (final entity in source.list()) {
      if (entity is File) {
        final relativePath = path.relative(entity.path, from: source.path);
        await entity.copy(path.join(target.path, relativePath));
      } else if (entity is Directory) {
        final relativePath = path.relative(entity.path, from: source.path);
        await _copyDirectory(entity, Directory(path.join(target.path, relativePath)));
      }
    }
  }

  String _createAnalysisOptionsContents() {
    var contents = '''
include: package:lints/core.yaml
''';
    if (_sdk.experiments.isNotEmpty) {
      contents +=
          '''

analyzer:
  enable-experiment:
${_sdk.experiments.map((experiment) => '    - $experiment').join('\n')}
''';
    }
    return contents;
  }

  Map<String, String> _dependencyVersions(Iterable<String> packages) {
    final allVersions = parsePubDependenciesFile(
      dependenciesFile: _dependenciesFile,
    );
    return {
      for (final package in packages) package: allVersions[package] ?? 'any',
    };
  }
}

/// Parses [dependenciesFile] as a JSON Map of Strings.
Map<String, String> parsePubDependenciesFile({required File dependenciesFile}) {
  final packageVersions =
      jsonDecode(dependenciesFile.readAsStringSync()) as Map;
  return packageVersions.cast<String, String>();
}

/// Build and return a `pubspec.yaml` file.
String createPubspec({
  required bool includeFlutterWeb,
  required String dartLanguageVersion,
  Map<String, String> dependencies = const {},
  Map<String, GitPackage> gitDependencies = const {},
  Map<String, List<FontAsset>> fonts = const {},
  List<String> assets = const [],
}) {
  var content =
      '''
name: dartpad_sample
environment:
  sdk: ^$dartLanguageVersion
dependencies:
''';

  if (includeFlutterWeb) {
    content += '''
  flutter:
    sdk: flutter
  flutter_test:
    sdk: flutter
''';
  }
  dependencies.forEach((name, version) {
    content += '  $name: $version\n';
  });
  gitDependencies.forEach((name, git) {
    content += '  $name:\n';
    content += '    git:\n';
    content += '      url: ${git.url}\n';
    content += '      ref: ${git.ref}\n';
    if (git.path != null) {
      content += '      path: ${git.path}\n';
    }
  });

  if (includeFlutterWeb) {
    content += '''
flutter:
  uses-material-design: true
''';
    if (assets.isNotEmpty) {
      content += '  assets:\n';
      for (final asset in assets) {
        content += '    - $asset\n';
      }
    }
    if (fonts.isNotEmpty) {
      content += '  fonts:\n';
      fonts.forEach((family, fontAssets) {
        content += '    - family: $family\n';
        content += '      fonts:\n';
        for (final fontAsset in fontAssets) {
          content += '        - asset: ${fontAsset.asset}\n';
          if (fontAsset.weight != null) {
            content += '          weight: ${fontAsset.weight}\n';
          }
        }
      });
    }
  }

  return content;
}

Future<int> runFlutterPubGet(
  Sdk sdk,
  String projectPath, {
  required LogFunction log,
}) async {
  final process = await runWithLogging(
    sdk.flutterToolPath,
    arguments: ['pub', 'get'],
    workingDirectory: projectPath,
    environment: {'PUB_CACHE': _pubCachePath},
    log: log,
  );
  return process.exitCode;
}

/// Builds the local pub cache directory and returns the path.
String get _pubCachePath {
  final pubCachePath = path.join(Directory.current.path, 'local_pub_cache');
  Directory(pubCachePath).createSync();
  return pubCachePath;
}
