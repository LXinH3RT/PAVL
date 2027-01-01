/// Windows 上的 HDR 原生输出宿主窗口。
///
/// Flutter 的播放纹理是 8 位 SDR，无法承载 PQ/HLG 信号。HDR 素材在 Windows
/// 上检测到之后，由 mpv 的 gpu-next/D3D11 把画面直接画进一个原生交换链
/// （`--vo=gpu-next --gpu-api=d3d11 --wid=<hwnd> --target-colorspace-hint=yes`），
/// 系统开启 HDR 时交换链即为 R10G10B10A2 + HDR10 色彩空间，不再经过 Flutter。
///
/// 这里的宿主窗口是一个无边框、不激活、不在任务栏显示的原生窗口，始终位于
/// Flutter 顶层窗口的正后方并铺满它的客户区；同时用 DWM 的 blur-behind
/// （空区域）让 Flutter 窗口的客户区可以透出后面的宿主窗口。播放页在原生
/// HDR 生效时把 Scaffold 背景改成透明、去掉 Video 纹理，只保留 Flutter 画的
/// 控制层，于是控制层仍然由 Flutter 绘制并正常响应鼠标键盘，视频画面则由
/// 后面的原生交换链提供。离开播放页或切集时关闭本对象，恢复 Flutter 的不透明
/// 背景。
///
/// 仅在 Windows 上使用；其它平台调用 [show] 直接返回 false。
library;

import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import '../util/app_log.dart';

/// 宿主窗口的原生封装。
class HdrNativeSurface {
  int? _hostHwnd;
  int? _flutterHwnd;
  bool _blurEnabled = false;
  bool _closed = false;
  Timer? _alignTimer;

  /// 传给 mpv `wid` 的宿主窗口句柄。
  int? get hostHwnd => _hostHwnd;

  /// 是否已经就绪。
  bool get isActive => _hostHwnd != null && !_closed;

  /// 创建宿主窗口、打开 Flutter 窗口的透明背景并开始跟随对齐。
  ///
  /// 返回 false 表示当前平台不支持或创建失败，调用方应保持原纹理播放。
  bool show() {
    if (!Platform.isWindows || _closed) return false;
    if (_hostHwnd != null) return true;
    final flutter = _findFlutterTopLevelWindow();
    if (flutter == 0) {
      logLine('play', 'HDR 原生输出：找不到 Flutter 顶层窗口');
      return false;
    }
    _flutterHwnd = flutter;

    final className = 'STATIC'.toNativeUtf16();
    final title = 'PAVL HDR host'.toNativeUtf16();
    try {
      // WS_POPUP 的最高位在 Dart 是正的 2^31，传给 Win32 的 32 位有符号
      // 参数前要写成等价的负数。
      const wsPopup = -2147483648;
      final host = CreateWindowEx(
        WINDOW_EX_STYLE.WS_EX_NOACTIVATE | WINDOW_EX_STYLE.WS_EX_TOOLWINDOW,
        className,
        title,
        wsPopup | WINDOW_STYLE.WS_CLIPSIBLINGS | WINDOW_STYLE.WS_CLIPCHILDREN,
        0,
        0,
        64,
        64,
        0,
        0,
        0,
        nullptr,
      );
      if (host == 0) {
        logLine('play', 'HDR 原生输出：创建宿主窗口失败');
        return false;
      }
      _hostHwnd = host;
      _enableBlurBehind(true);
      _align();
      // 第一次显示用不激活的方式，避免抢走 Flutter 窗口的焦点。
      ShowWindow(host, SHOW_WINDOW_CMD.SW_SHOWNOACTIVATE);
      _alignTimer = Timer.periodic(
        const Duration(milliseconds: 33),
        (_) => _align(),
      );
      logLine('play', 'HDR 原生输出：宿主窗口已就绪（hwnd=$host）');
      return true;
    } catch (error) {
      logLine('play', 'HDR 原生输出：创建宿主窗口异常：$error');
      _closeNative();
      return false;
    } finally {
      calloc.free(className);
      calloc.free(title);
    }
  }

  /// 关闭宿主窗口并恢复 Flutter 窗口的不透明背景。
  void close() {
    if (_closed) return;
    _closed = true;
    _alignTimer?.cancel();
    _alignTimer = null;
    _closeNative();
  }

  void _closeNative() {
    final flutter = _flutterHwnd;
    if (flutter != null && _blurEnabled) {
      _enableBlurBehind(false);
    }
    final host = _hostHwnd;
    _hostHwnd = null;
    if (host != null && host != 0) {
      DestroyWindow(host);
    }
    _flutterHwnd = null;
  }

  /// 让 Flutter 顶层窗口的客户区透出后面的宿主窗口。
  ///
  /// 用空区域调用 DwmEnableBlurBehindWindow：DWM 把该窗口当作带透明背景的
  /// 玻璃窗口合成，Flutter 没有绘制内容的区域（alpha=0）就能看到后方的
  /// 宿主窗口；Flutter 自己画的控制层、文字、按钮仍然正常叠在上面。
  void _enableBlurBehind(bool enable) {
    final flutter = _flutterHwnd;
    if (flutter == null) return;
    final blur = calloc<DWM_BLURBEHIND>();
    int region = 0;
    try {
      blur.ref.dwFlags = DWM_BB_ENABLE;
      blur.ref.fEnable = enable ? 1 : 0;
      if (enable) {
        region = CreateRectRgn(0, 0, -1, -1);
        blur.ref.hRgnBlur = region;
      } else {
        blur.ref.hRgnBlur = 0;
      }
      blur.ref.fTransitionOnMaximized = 0;
      final hr = DwmEnableBlurBehindWindow(flutter, blur);
      _blurEnabled = enable;
      logLine('play', 'HDR 原生输出：DWM 透明背景${enable ? '开' : '关'} hr=$hr');
    } catch (error) {
      logLine('play', 'HDR 原生输出：设置 DWM 透明背景失败：$error');
    } finally {
      if (region != 0) DeleteObject(region);
      calloc.free(blur);
    }
  }

  /// 把宿主窗口放到 Flutter 顶层窗口的正后方，并铺满它的客户区。
  void _align() {
    if (_closed) return;
    final flutter = _flutterHwnd;
    final host = _hostHwnd;
    if (flutter == null || host == null) return;
    if (IsIconic(flutter) != 0) {
      ShowWindow(host, SHOW_WINDOW_CMD.SW_HIDE);
      return;
    }
    final rect = calloc<RECT>();
    final origin = calloc<POINT>();
    try {
      if (GetClientRect(flutter, rect) == 0) return;
      origin.ref.x = 0;
      origin.ref.y = 0;
      if (ClientToScreen(flutter, origin) == 0) return;
      final w = rect.ref.right - rect.ref.left;
      final h = rect.ref.bottom - rect.ref.top;
      if (w <= 0 || h <= 0) return;
      final topmost = (GetWindowLongPtr(flutter, WINDOW_LONG_PTR_INDEX.GWL_EXSTYLE) & WINDOW_EX_STYLE.WS_EX_TOPMOST) != 0;
      if (topmost) {
        // Flutter 窗口置顶时下面的宿主窗口也要置顶，否则会被其它置顶窗口
        // 挤到 Flutter 前面或后面乱序。
        SetWindowPos(
          host,
          HWND_TOPMOST,
          origin.ref.x,
          origin.ref.y,
          w,
          h,
          SET_WINDOW_POS_FLAGS.SWP_NOACTIVATE | SET_WINDOW_POS_FLAGS.SWP_SHOWWINDOW,
        );
      }
      // hWndInsertAfter 传 Flutter 窗口：宿主窗口紧跟在它后面（Z 序下方）。
      SetWindowPos(
        host,
        flutter,
        origin.ref.x,
        origin.ref.y,
        w,
        h,
        SET_WINDOW_POS_FLAGS.SWP_NOACTIVATE | SET_WINDOW_POS_FLAGS.SWP_SHOWWINDOW,
      );
    } finally {
      calloc.free(rect);
      calloc.free(origin);
    }
  }

  /// 找到本进程的 Flutter 顶层窗口（runner 模板的窗口类）。
  int _findFlutterTopLevelWindow() {
    final found = <int>[];
    final currentPid = pid;
    int enumProc(int hwnd, int lparam) {
      if (found.isNotEmpty) return 0;
      final outPid = calloc<UINT>();
      try {
        GetWindowThreadProcessId(hwnd, outPid);
        if (outPid.value != currentPid) return 1;
      } finally {
        calloc.free(outPid);
      }
      final buffer = calloc<Uint16>(128).cast<Utf16>();
      try {
        final n = GetClassName(hwnd, buffer, 128);
        if (n > 0 && buffer.toDartString(length: n) == 'FLUTTER_RUNNER_WIN32_WINDOW') {
          found.add(hwnd);
          return 0;
        }
      } finally {
        calloc.free(buffer);
      }
      return 1;
    }

    final callback = NativeCallable<WNDENUMPROC>.isolateLocal(
      enumProc,
      exceptionalReturn: 1,
    );
    try {
      EnumWindows(callback.nativeFunction, 0);
    } finally {
      callback.close();
    }
    return found.isEmpty ? 0 : found.first;
  }
}
