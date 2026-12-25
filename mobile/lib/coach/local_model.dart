import 'dart:async';

import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';

/// An AI model that runs on the phone itself: downloaded once, then works offline.
abstract class LocalModel {
  String get name;

  /// Size of the one-time download, for the Settings screen.
  int get downloadBytes;

  Future<bool> isInstalled();

  /// Downloads and activates the model; emits percent done (0-100).
  Stream<int> install();

  Future<void> delete();

  /// One reply to [prompt] under [system] instructions.
  Future<String> generate(String system, String prompt);
}

/// Gemma 4 E2B (Apache-2.0, no Hugging Face token needed) through flutter_edge_ai's
/// LiteRT-LM engine. Android needs minSdk 30 and arm64; GPU first, CPU fallback.
class EdgeAiGemma implements LocalModel {
  static final _variant = LiteRtLmModels.gemma4E2bIt.generic;
  static const _file = 'gemma-4-E2B-it.litertlm';

  /// The library names a model by its file name without the extension.
  static const _modelId = 'gemma-4-E2B-it';
  static Future<void>? _ready;

  InferenceModel? _model;

  static Future<void> _init() =>
      _ready ??= FlutterEdgeAi.initialize(inferenceEngines: [LiteRtLmEngine()]);

  @override
  String get name => 'Gemma 4 E2B';

  @override
  int get downloadBytes => 2588147712;

  /// The installation of our model, if any. It survives an app update (the
  /// install record and file stay in app storage), so this finds a model
  /// downloaded by an earlier build.
  static Future<InstallationInfo?> _installation() async {
    final all = await FlutterEdgeAi.listInstallations(type: ModelManagementType.inference);
    for (final i in all) {
      if (i.state == InstallationState.installed && (i.displayName == _modelId || i.files.contains(_file))) return i;
    }
    return null;
  }

  @override
  Future<bool> isInstalled() async {
    await _init();
    if (await _installation() != null) return true;
    return await FlutterEdgeAi.isModelInstalled(_modelId) || await FlutterEdgeAi.isModelInstalled(_file);
  }

  @override
  Stream<int> install() {
    final out = StreamController<int>();
    () async {
      try {
        await _init();
        await FlutterEdgeAi.installModelFromCatalog(_variant)
            .withProgress((p) { if (!out.isClosed) out.add(p); })
            .install();
        out.add(100);
      } catch (e, st) {
        out.addError(e, st);
      } finally {
        await out.close();
      }
    }();
    return out.stream;
  }

  @override
  Future<void> delete() async {
    await _init();
    await _model?.close();
    _model = null;
    final i = await _installation();
    await FlutterEdgeAi.uninstallModel(i?.installationId ?? _modelId);
  }

  @override
  Future<String> generate(String system, String prompt) async {
    await _init();
    // Text only, so a small context is enough; keeping the model loaded makes the next call fast.
    // After an app restart or update the file is still installed but may not be active yet.
    if (_model == null && !FlutterEdgeAi.hasActiveModel()) {
      final i = await _installation();
      if (i != null && !i.isActive) await FlutterEdgeAi.activateModel(i.installationId);
    }
    final model = _model ??= await FlutterEdgeAi.getActiveModel(
      maxTokens: 2048,
      preferredBackend: PreferredBackend.gpu,
    );
    final chat = await model.openChat(
      modelType: ModelType.gemma4,
      systemInstruction: system,
      temperature: 0.4,
      topK: 40,
      maxOutputTokens: 400,
    );
    try {
      await chat.addQueryChunk(Message(text: prompt, isUser: true));
      final r = await chat.generateChatResponse();
      return switch (r) {
        TextResponse(:final token) => token,
        _ => '',
      };
    } finally {
      await chat.close();
    }
  }
}
