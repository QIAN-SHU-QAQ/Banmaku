import 'dart:async';
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;
import '../../models/video_quality_settings.dart';

export '../../models/video_quality_settings.dart';

Size? upscaleOutputSize(
  UpscalePreset preset,
  VideoParams video,
  Size viewport, {
  VideoQualitySettings settings = const VideoQualitySettings(),
}) {
  if (preset == UpscalePreset.original) return null;
  final rotated = video.rotate == 90 || video.rotate == 270;
  final sourceWidth = (rotated ? video.h : video.w) ?? 0;
  final sourceHeight = (rotated ? video.w : video.h) ?? 0;
  final width = (rotated ? video.dh : video.dw) ?? sourceWidth;
  final height = (rotated ? video.dw : video.dh) ?? sourceHeight;
  if (width <= 0 || height <= 0 || sourceWidth <= 0 || sourceHeight <= 0) {
    return null;
  }
  final landscape = width >= height;
  final limit = settings.resolution.height;
  final maxWidth = landscape ? limit * 16 / 9 : limit.toDouble();
  final maxHeight = landscape ? limit.toDouble() : limit * 16 / 9;
  final scale = [
    viewport.width / width,
    viewport.height / height,
    maxWidth / width,
    maxHeight / height,
    settings.maxScale,
  ].reduce(math.min);
  final targetWidth = (width * scale).floor();
  final targetHeight = (height * scale).floor();
  // These match each upstream shader's WHEN expression.
  if (targetWidth <= sourceWidth * preset.minimumScale ||
      targetHeight <= sourceHeight * preset.minimumScale) {
    return null;
  }
  return Size(targetWidth.toDouble(), targetHeight.toDouble());
}

bool isHardwareUpscaleRenderer(String renderer) {
  final value = renderer.toLowerCase();
  return (value.contains('direct3d11') || value.contains('d3d11')) &&
      !const [
        'swiftshader',
        'basic render',
        'software',
        'warp',
        'llvmpipe',
      ].any(value.contains);
}

final _passAverage = RegExp(r": last \d+us avg ([1-9]\d*)us peak \d+us$");

int? upscalePassTiming(UpscalePreset preset, String line) {
  if (preset == UpscalePreset.original ||
      !line.startsWith("pass 'user shader: ${preset.outputPass} (")) {
    return null;
  }
  return int.tryParse(_passAverage.firstMatch(line)?.group(1) ?? '');
}

enum UpscaleStatus {
  original,
  waiting,
  paused,
  small,
  unsupported,
  sampling,
  active,
  failed,
}

class VideoUpscale extends ChangeNotifier {
  VideoUpscale(this._player, this._native);

  static const _normalLogs = 'all=error,libmpv_render=v';
  static const _traceLogs = 'all=error,libmpv_render=trace';
  static const _shaderProperty = 'glsl-shaders';

  final Player _player;
  final NativePlayer _native;
  _MpvUpscaleApi? _api;
  VideoController? _controller;
  StreamSubscription<PlayerLog>? _logs;
  StreamSubscription<VideoParams>? _params;
  StreamSubscription<bool>? _playing;
  Timer? _debounce;
  Timer? _sampleTimeout;
  Size _viewport = Size.zero;
  VideoParams _video = const VideoParams();
  Size? _target;
  bool _sizeOverridden = false;
  bool _closed = false;
  bool _ready = false;
  int _revision = 0;
  Future<void> _operations = Future.value();

  VideoQualitySettings settings = const VideoQualitySettings();
  UpscalePreset get preset =>
      settings.enabled ? settings.preset : UpscalePreset.original;
  UpscaleStatus status = UpscaleStatus.original;
  String? renderer;
  int? passAverageUs;
  String? failureReason;

  Size? get inputSize => switch ((_video.w, _video.h)) {
    (final int w, final int h) when w > 0 && h > 0 => Size(
      w.toDouble(),
      h.toDouble(),
    ),
    _ => null,
  };

  Size? get outputSize {
    final rect = _controller?.rect.value;
    return rect != null && !rect.isEmpty ? rect.size : null;
  }

  Future<void> initialize() async {
    try {
      final handle = await _native.handle;
      if (_closed) return;
      final api = _MpvUpscaleApi(handle);
      _logs = _player.stream.log.listen(_onLog);
      api.set(_shaderProperty, '');
      api.set('msg-level', _normalLogs);
      api.useScopedLogs();
      _api = api;
      _params = _player.stream.videoParams.listen((video) {
        _video = video;
        _schedule();
      });
      _playing = _player.stream.playing.listen((playing) {
        if (playing && status == UpscaleStatus.paused) {
          _schedule(immediate: true);
        }
      });
    } catch (_) {
      // The regular player remains usable when the installed DLL lacks this API.
    }
  }

  void attach(VideoController controller) {
    _controller = controller;
    controller.rect.addListener(notifyListeners);
  }

  void setReady(bool ready) {
    if (_ready == ready) return;
    _ready = ready;
    _schedule();
  }

  void setViewport(Size size) {
    if (_viewport == size) return;
    _viewport = size;
    _schedule();
  }

  void select(UpscalePreset value) {
    configure(
      settings.copyWith(
        enabled: value != UpscalePreset.original,
        preset: value == UpscalePreset.original ? null : value,
      ),
    );
  }

  void configure(VideoQualitySettings value) {
    settings = value;
    failureReason = null;
    _schedule(immediate: true);
  }

  void _schedule({bool immediate = false}) {
    if (_closed || (preset == UpscalePreset.original && !immediate)) return;
    _sampleTimeout?.cancel();
    _debounce?.cancel();
    final revision = ++_revision;
    _debounce = Timer(
      immediate ? Duration.zero : const Duration(milliseconds: 220),
      () {
        _operations = _operations.then((_) => _apply(revision));
      },
    );
  }

  Future<void> _reset() async {
    _api?.set('msg-level', _normalLogs);
    _api?.set(_shaderProperty, '');
    _api?.set('sharpen', '0');
    _api?.set('deband', 'no');
    if (_sizeOverridden) {
      await _controller?.setSize();
      _sizeOverridden = false;
    }
  }

  Future<void> _apply(int revision) async {
    if (_closed || revision != _revision) return;
    try {
      _update(UpscaleStatus.waiting);
      await _reset();
      if (_closed || revision != _revision) return;
      if (preset == UpscalePreset.original) {
        _update(UpscaleStatus.original);
        return;
      }
      if (!_ready || inputSize == null || _viewport.isEmpty) return;
      final api = _api;
      final controller = _controller;
      if (api == null ||
          controller == null ||
          !isHardwareUpscaleRenderer(renderer ?? '')) {
        failureReason = '当前未检测到可用于超分的 D3D11 硬件渲染器';
        _update(UpscaleStatus.unsupported);
        return;
      }
      final target = upscaleOutputSize(
        preset,
        _video,
        _viewport,
        settings: settings,
      );
      if (target == null) {
        _update(UpscaleStatus.small);
        return;
      }
      if (!_player.state.playing) {
        _update(UpscaleStatus.paused);
        return;
      }
      final path = p.join(
        p.dirname(Platform.resolvedExecutable),
        'data',
        'flutter_assets',
        'assets',
        'shaders',
        preset.asset,
      );
      if (!File(path).existsSync()) {
        failureReason = '算法文件缺失，请重新解压完整安装包';
        _update(UpscaleStatus.failed);
        return;
      }
      _sizeOverridden = true;
      await controller.setSize(
        width: target.width.toInt(),
        height: target.height.toInt(),
      );
      if (_closed || revision != _revision) return;
      _target = target;
      _update(UpscaleStatus.sampling);
      api.set('sharpen', settings.sharpen.toString());
      api.set('deband', settings.deband ? 'yes' : 'no');
      api.set('msg-level', _traceLogs);
      api.addShader(path);
      _sampleTimeout = Timer(const Duration(seconds: 4), _fail);
    } catch (error) {
      failureReason = '应用画质参数失败 $error';
      if (!_closed && revision == _revision) _fail();
    }
  }

  void _onLog(PlayerLog log) {
    if (_closed || log.prefix != 'libmpv_render') return;
    if (log.text.startsWith("GL_RENDERER='")) {
      renderer = log.text.substring(13).replaceFirst(RegExp(r"'$"), '');
      return;
    }
    if (status != UpscaleStatus.sampling && status != UpscaleStatus.active) {
      return;
    }
    if (log.level == 'error' || log.level == 'fatal') {
      failureReason =
          log.text.length > 240 ? log.text.substring(0, 240) : log.text;
      _fail();
      return;
    }
    if (status != UpscaleStatus.sampling || outputSize != _target) return;
    final average = upscalePassTiming(preset, log.text);
    if (average == null) return;
    _sampleTimeout?.cancel();
    _api?.set('msg-level', _normalLogs);
    passAverageUs = average;
    status = UpscaleStatus.active;
    notifyListeners();
  }

  void _fail() {
    failureReason ??= '验证超时，未取得当前算法的有效 GPU 执行计时';
    _sampleTimeout?.cancel();
    _update(UpscaleStatus.failed);
    _operations = _operations.then((_) async {
      if (_closed || status != UpscaleStatus.failed) return;
      try {
        await _reset();
      } catch (_) {
        // A player that is already closing may reject runtime properties.
      }
      if (!_closed && status == UpscaleStatus.failed) notifyListeners();
    });
  }

  void _update(UpscaleStatus value) {
    status = value;
    passAverageUs = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    _debounce?.cancel();
    _sampleTimeout?.cancel();
    unawaited(_logs?.cancel());
    unawaited(_params?.cancel());
    unawaited(_playing?.cancel());
    _controller?.rect.removeListener(notifyListeners);
    super.dispose();
  }
}

class _MpvUpscaleApi {
  _MpvUpscaleApi(int handle) : _handle = Pointer<Void>.fromAddress(handle);

  static final _dll = DynamicLibrary.open('libmpv-2.dll');
  static final _setProperty = _dll.lookupFunction<
    Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>),
    int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>)
  >('mpv_set_property_string');
  static final _requestLogs = _dll.lookupFunction<
    Int32 Function(Pointer<Void>, Pointer<Utf8>),
    int Function(Pointer<Void>, Pointer<Utf8>)
  >('mpv_request_log_messages');
  static final _command = _dll.lookupFunction<
    Int32 Function(Pointer<Void>, Pointer<Pointer<Utf8>>),
    int Function(Pointer<Void>, Pointer<Pointer<Utf8>>)
  >('mpv_command');

  final Pointer<Void> _handle;

  void set(String key, String value) => using((arena) {
    _check(
      _setProperty(
        _handle,
        key.toNativeUtf8(allocator: arena),
        value.toNativeUtf8(allocator: arena),
      ),
    );
  });

  void useScopedLogs() => using((arena) {
    _check(
      _requestLogs(_handle, 'terminal-default'.toNativeUtf8(allocator: arena)),
    );
  });

  void addShader(String path) => using((arena) {
    final args = ['change-list', 'glsl-shaders', 'append', path];
    final pointer = arena<Pointer<Utf8>>(args.length + 1);
    for (var index = 0; index < args.length; index++) {
      pointer[index] = args[index].toNativeUtf8(allocator: arena);
    }
    pointer[args.length] = nullptr;
    _check(_command(_handle, pointer));
  });

  void _check(int result) {
    if (result < 0) throw StateError('libmpv: $result');
  }
}
