/// 服务端的原生 Windows 进度窗口，供更新下载等耗时操作显示进度。
///
/// 窗口必须在**独立 isolate** 里创建并阻塞在 `GetMessageW` 上。Dart 的事件
/// 回调会被调度到线程池里的不同操作系统线程，而 Win32 窗口属于创建它的
/// 线程；若在同一个事件循环里 `await` 网络流，窗口消息不会被处理，窗口也
/// 可能随线程回收而消失。这里沿用 `tray.dart` 的做法：独立 isolate 负责
/// 窗口与消息循环，主 isolate 只通过 `PostMessageW` 把进度送过来，HTTP
/// 服务照常响应。
library;

import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

/// 服务端进度窗口句柄。创建后通过 [update] 推字节进度，结束时调用 [close]。
class NativeProgressDialog {
  NativeProgressDialog._(
    this._hwnd,
    this._total,
    this._isolate,
    this._port,
    this._closed,
  );

  final int _hwnd;
  final int _total;
  final Isolate _isolate;
  final ReceivePort _port;
  final Completer<void> _closed;

  int _lastPermille = -1;
  int _lastPostedAt = 0;
  Future<void>? _closingFuture;

  /// 创建并显示进度窗口；窗口正常出现后返回句柄，失败返回 null。
  ///
  /// [total] 为总字节数（未知传 0）。[initialStatus] 是收到第一个进度回调
  /// 前显示在进度条下方的文字。窗口起不来不应影响下载本身，调用方拿到
  /// null 后照旧在后台下载即可。
  static Future<NativeProgressDialog?> start({
    String title = 'PAVL 服务端更新',
    String heading = '正在下载更新包…',
    required int total,
    String initialStatus = '正在连接…',
  }) async {
    if (!Platform.isWindows) return null;
    final port = ReceivePort();
    final ready = Completer<int>();
    final closed = Completer<void>();
    final subscription = port.listen((message) {
      if (message is! int) return;
      if (!ready.isCompleted) {
        ready.complete(message);
      } else if (message == _msgClosed && !closed.isCompleted) {
        closed.complete();
      }
    });

    Isolate isolate;
    try {
      isolate = await Isolate.spawn(
        _progressIsolateMain,
        <Object>[port.sendPort, title, heading, initialStatus, total],
        debugName: 'pavl-progress',
      );
    } catch (_) {
      await subscription.cancel();
      port.close();
      return null;
    }

    final hwnd = await ready.future.timeout(
      const Duration(seconds: 3),
      onTimeout: () => 0,
    );
    if (hwnd <= 0) {
      isolate.kill(priority: Isolate.immediate);
      await subscription.cancel();
      port.close();
      return null;
    }
    return NativeProgressDialog._(hwnd, total, isolate, port, closed);
  }

  /// 更新进度条与文字。百分比变化或距上次发送满 200 ms 才发一条消息，
  /// 免得小块高频回调把窗口线程的消息队列塞满。
  void update(int received) {
    if (_closingFuture != null) return;
    final permille = _total > 0
        ? (received * 1000 ~/ _total).clamp(0, 1000)
        : 0;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (permille == _lastPermille && now - _lastPostedAt < 200) return;
    _lastPermille = permille;
    _lastPostedAt = now;
    _postMessage(_hwnd, _wmProgress, received, 0);
  }

  /// 关闭窗口并等窗口线程退出。重复调用安全。
  Future<void> close() => _closingFuture ??= _close();

  Future<void> _close() async {
    _postMessage(_hwnd, _wmDone, 0, 0);
    try {
      await _closed.future.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      _isolate.kill(priority: Isolate.immediate);
    }
    _port.close();
  }
}

// ---------------------------------------------------------------------------
// 窗口 isolate
// ---------------------------------------------------------------------------

const int _msgClosed = -1;

const int _wmClose = 0x0010;
const int _wmDestroy = 0x0002;
const int _wmSetFont = 0x0030;
const int _wmCtlColorStatic = 0x0138;
const int _logPixelsX = 88;
const int _defaultCharset = 1;
const int _cleartypeQuality = 5;

/// 自定义 WM_APP 消息：主 isolate 用来送进度、请求关闭。
const int _wmProgress = 0x8000 + 21;
const int _wmDone = 0x8000 + 22;

const int _wsPopup = 0x80000000;
const int _wsCaption = 0x00C00000;
const int _wsChild = 0x40000000;
const int _wsVisible = 0x10000000;
const int _wsExAppWindow = 0x00040000;
const int _ssNoPrefix = 0x00000080;
const int _pbsSmooth = 0x00000001;

const int _pbmSetPos = 0x0402;
const int _pbmSetRange32 = 0x0406;

const int _colorWindow = 5;
const int _defaultGuiFont = 17;
const int _idiApplication = 32512;
const int _idcArrow = 32512;
const int _smCxScreen = 0;
const int _smCyScreen = 1;
const int _swShowNormal = 1;
const int _iccProgressClass = 0x00000020;

const int _windowWidth = 528;
const int _windowHeight = 184;
const int _contentLeft = 24;
const int _contentWidth = 464;

void _progressIsolateMain(List<Object> args) {
  final SendPort reply = args[0] as SendPort;
  final String title = args[1] as String;
  final String heading = args[2] as String;
  final String initialStatus = args[3] as String;
  final int total = args[4] as int;

  final instance = _getModuleHandle(nullptr);
  var dpi = 96;
  final screenDc = _getDC(0);
  if (screenDc != 0) {
    final reported = _getDeviceCaps(screenDc, _logPixelsX);
    if (reported > 0) dpi = reported;
    _releaseDC(0, screenDc);
  }
  int sc(int value) => (value * dpi / 96).round();
  final className = _toWide(
    'PavlProgressWnd_${pid}_${DateTime.now().microsecondsSinceEpoch}',
  );
  final windowName = _toWide(title);
  var created = false;
  var progressHwnd = 0;
  var statusHwnd = 0;
  var lastPermille = -1;
  var destroyed = false;

  int proc(int hwnd, int message, int wParam, int lParam) {
    switch (message) {
      case _wmProgress:
        final received = wParam;
        final permille =
            total > 0 ? (received * 1000 ~/ total).clamp(0, 1000) : 0;
        if (permille != lastPermille && progressHwnd != 0) {
          lastPermille = permille;
          _sendMessage(progressHwnd, _pbmSetPos, permille, 0);
        }
        if (statusHwnd != 0) {
          final wide = _toWide(_progressStatusText(received, total));
          _setWindowText(statusHwnd, wide);
          _free(wide.cast());
        }
        return 0;
      case _wmDone:
        if (!destroyed) {
          destroyed = true;
          _destroyWindow(hwnd);
        }
        return 0;
      case _wmClose:
        // 没有取消按钮：下载期间点标题栏关闭（Alt+F4）不中断更新，等下载
        // 结束或失败后由主 isolate 关闭窗口。
        return 0;
      case _wmDestroy:
        _postQuitMessage(0);
        return 0;
      case _wmCtlColorStatic:
        return _getSysColorBrush(_colorWindow);
      default:
        return _defWindowProc(hwnd, message, wParam, lParam);
    }
  }

  final wndProc = NativeCallable<_WndProcNative>.isolateLocal(
    proc,
    exceptionalReturn: 0,
  );
  try {
    final common = _alloc<_InitCommonControlsEx>(sizeOf<_InitCommonControlsEx>());
    common.ref
      ..dwSize = sizeOf<_InitCommonControlsEx>()
      ..dwICC = _iccProgressClass;
    _initCommonControlsEx(common);
    _free(common.cast());

    final wc = _alloc<_WndClassEx>(sizeOf<_WndClassEx>());
    final style = wc.ref;
    style.cbSize = sizeOf<_WndClassEx>();
    style.style = 0;
    style.lpfnWndProc = wndProc.nativeFunction;
    style.cbClsExtra = 0;
    style.cbWndExtra = 0;
    style.hInstance = instance;
    style.hIcon = _loadIcon(0, Pointer<Uint16>.fromAddress(_idiApplication));
    style.hCursor = _loadCursor(0, Pointer<Uint16>.fromAddress(_idcArrow));
    style.hbrBackground = _colorWindow + 1;
    style.lpszMenuName = nullptr;
    style.lpszClassName = className;
    style.hIconSm = style.hIcon;
    _registerClassEx(wc);
    _free(wc.cast());

    final screenW = _getSystemMetrics(_smCxScreen);
    final screenH = _getSystemMetrics(_smCyScreen);
    final windowWidth = sc(_windowWidth);
    final windowHeight = sc(_windowHeight);
    var x = (screenW - windowWidth) ~/ 2;
    var y = (screenH - windowHeight) ~/ 2;
    if (x < 0) x = 0;
    if (y < 0) y = 0;

    final hwnd = _createWindowEx(
      _wsExAppWindow,
      className,
      windowName,
      _wsPopup | _wsCaption,
      x,
      y,
      windowWidth,
      windowHeight,
      0,
      0,
      instance,
      0,
    );
    if (hwnd == 0) {
      reply.send(0);
      return;
    }
    created = true;

    // 服务端进程已声明 DPI 感知，窗口尺寸、控件位置与字号都要按系统 DPI
    // 放大；否则在 150%/200% 缩放的屏幕上这个小窗会缩成一小块。
    final face = _toWide('Microsoft YaHei UI');
    final headingFont = _createFont(
      -sc(16), 0, 0, 0, 600, 0, 0, 0, _defaultCharset, 0, 0, _cleartypeQuality, 0, face,
    );
    final bodyFont = _createFont(
      -sc(14), 0, 0, 0, 400, 0, 0, 0, _defaultCharset, 0, 0, _cleartypeQuality, 0, face,
    );
    _free(face.cast());
    final fallbackFont = _getStockObject(_defaultGuiFont);
    final headingUse = headingFont != 0 ? headingFont : fallbackFont;
    final bodyUse = bodyFont != 0 ? bodyFont : fallbackFont;

    final headingWide = _toWide(heading);
    final initialWide = _toWide(initialStatus);
    final staticClass = _toWide('STATIC');
    final progressClass = _toWide('msctls_progress32');
    var label = 0;
    var progress = 0;
    var status = 0;
    try {
      label = _createControl(
        staticClass,
        headingWide,
        _wsChild | _wsVisible | _ssNoPrefix,
        sc(_contentLeft),
        sc(20),
        sc(_contentWidth),
        sc(24),
        hwnd,
        instance,
      );
      progress = _createControl(
        progressClass,
        nullptr,
        _wsChild | _wsVisible | _pbsSmooth,
        sc(_contentLeft),
        sc(56),
        sc(_contentWidth),
        sc(22),
        hwnd,
        instance,
      );
      status = _createControl(
        staticClass,
        initialWide,
        _wsChild | _wsVisible | _ssNoPrefix,
        sc(_contentLeft),
        sc(90),
        sc(_contentWidth),
        sc(24),
        hwnd,
        instance,
      );
    } finally {
      _free(headingWide.cast());
      _free(initialWide.cast());
      _free(staticClass.cast());
      _free(progressClass.cast());
    }
    progressHwnd = progress;
    statusHwnd = status;
    if (label != 0) _sendMessage(label, _wmSetFont, headingUse, 1);
    if (progress != 0) _sendMessage(progress, _wmSetFont, bodyUse, 1);
    if (status != 0) _sendMessage(status, _wmSetFont, bodyUse, 1);
    if (progress != 0) {
      _sendMessage(progress, _pbmSetRange32, 0, 1000);
      _sendMessage(progress, _pbmSetPos, 0, 0);
    }

    _showWindow(hwnd, _swShowNormal);
    _updateWindow(hwnd);
    _setForegroundWindow(hwnd);
    reply.send(hwnd);

    // 阻塞消息循环：窗口线程绝不能回到线程池。
    final msg = _alloc<_Msg>(sizeOf<_Msg>());
    try {
      var result = _getMessage(msg, 0, 0, 0);
      while (result > 0) {
        _translateMessage(msg);
        _dispatchMessage(msg);
        result = _getMessage(msg, 0, 0, 0);
      }
    } finally {
      _free(msg.cast());
      if (headingFont != 0) _deleteObject(headingFont);
      if (bodyFont != 0) _deleteObject(bodyFont);
    }
  } finally {
    _unregisterClass(className, instance);
    _free(className.cast());
    _free(windowName.cast());
    wndProc.close();
    if (created) reply.send(_msgClosed);
  }
}

int _createControl(
  Pointer<Uint16> className,
  Pointer<Uint16> text,
  int style,
  int x,
  int y,
  int width,
  int height,
  int parent,
  int instance,
) {
  return _createWindowEx(
    0,
    className,
    text,
    style,
    x,
    y,
    width,
    height,
    parent,
    0,
    instance,
    0,
  );
}

String _progressStatusText(int received, int total) {
  if (total <= 0) return '已下载 ${_sizeText(received)}';
  final percent = (received * 100 / total).clamp(0, 100).round();
  return '已下载 ${_sizeText(received)} / ${_sizeText(total)}（$percent%）';
}

String _sizeText(int bytes) {
  const mb = 1024 * 1024;
  if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(1)} MB';
  return '${(bytes / 1024).round()} KB';
}

// ---------------------------------------------------------------------------
// Win32 绑定
// ---------------------------------------------------------------------------

typedef _WndProcNative = IntPtr Function(IntPtr, Uint32, Uint64, Int64);

final class _WndClassEx extends Struct {
  @Uint32()
  external int cbSize;

  @Uint32()
  external int style;

  external Pointer<NativeFunction<_WndProcNative>> lpfnWndProc;

  @Int32()
  external int cbClsExtra;

  @Int32()
  external int cbWndExtra;

  @IntPtr()
  external int hInstance;

  @IntPtr()
  external int hIcon;

  @IntPtr()
  external int hCursor;

  @IntPtr()
  external int hbrBackground;

  external Pointer<Uint16> lpszMenuName;

  external Pointer<Uint16> lpszClassName;

  @IntPtr()
  external int hIconSm;
}

final class _Point extends Struct {
  @Int32()
  external int x;

  @Int32()
  external int y;
}

final class _Msg extends Struct {
  @IntPtr()
  external int hwnd;

  @Uint32()
  external int message;

  @UintPtr()
  external int wParam;

  @IntPtr()
  external int lParam;

  @Uint32()
  external int time;

  external _Point pt;

  @Uint32()
  external int lPrivate;
}

final class _InitCommonControlsEx extends Struct {
  @Uint32()
  external int dwSize;

  @Uint32()
  external int dwICC;
}

final DynamicLibrary _msvcrt = DynamicLibrary.open('msvcrt.dll');
final DynamicLibrary _user32 = DynamicLibrary.open('user32.dll');
final DynamicLibrary _gdi32 = DynamicLibrary.open('gdi32.dll');
final DynamicLibrary _comctl32 = DynamicLibrary.open('comctl32.dll');
final DynamicLibrary _kernel32 = DynamicLibrary.open('kernel32.dll');

final _callocNative = _msvcrt.lookupFunction<Pointer<Void> Function(UintPtr, UintPtr),
    Pointer<Void> Function(int, int)>('calloc');
final _freeNative =
    _msvcrt.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('free');

final _registerClassEx = _user32.lookupFunction<
    Uint16 Function(Pointer<_WndClassEx>),
    int Function(Pointer<_WndClassEx>)>('RegisterClassExW');
final _unregisterClass = _user32.lookupFunction<
    Int32 Function(Pointer<Uint16>, IntPtr),
    int Function(Pointer<Uint16>, int)>('UnregisterClassW');
final _createWindowEx = _user32.lookupFunction<
    IntPtr Function(Uint32, Pointer<Uint16>, Pointer<Uint16>, Uint32, Int32,
        Int32, Int32, Int32, IntPtr, IntPtr, IntPtr, IntPtr),
    int Function(int, Pointer<Uint16>, Pointer<Uint16>, int, int, int, int, int,
        int, int, int, int)>('CreateWindowExW');
final _defWindowProc = _user32.lookupFunction<
    IntPtr Function(IntPtr, Uint32, Uint64, Int64),
    int Function(int, int, int, int)>('DefWindowProcW');
final _destroyWindow =
    _user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('DestroyWindow');
final _showWindow =
    _user32.lookupFunction<Int32 Function(IntPtr, Int32), int Function(int, int)>('ShowWindow');
final _updateWindow =
    _user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('UpdateWindow');
final _setForegroundWindow =
    _user32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('SetForegroundWindow');
final _getMessage = _user32.lookupFunction<
    Int32 Function(Pointer<_Msg>, IntPtr, Uint32, Uint32),
    int Function(Pointer<_Msg>, int, int, int)>('GetMessageW');
final _translateMessage =
    _user32.lookupFunction<Int32 Function(Pointer<_Msg>), int Function(Pointer<_Msg>)>('TranslateMessage');
final _dispatchMessage = _user32.lookupFunction<
    IntPtr Function(Pointer<_Msg>),
    int Function(Pointer<_Msg>)>('DispatchMessageW');
final _postMessage = _user32.lookupFunction<
    Int32 Function(IntPtr, Uint32, UintPtr, IntPtr),
    int Function(int, int, int, int)>('PostMessageW');
final _sendMessage = _user32.lookupFunction<
    IntPtr Function(IntPtr, Uint32, UintPtr, IntPtr),
    int Function(int, int, int, int)>('SendMessageW');
final _postQuitMessage =
    _user32.lookupFunction<Void Function(Int32), void Function(int)>('PostQuitMessage');
final _setWindowText = _user32.lookupFunction<
    Int32 Function(IntPtr, Pointer<Uint16>),
    int Function(int, Pointer<Uint16>)>('SetWindowTextW');
final _getSysColorBrush =
    _user32.lookupFunction<IntPtr Function(Int32), int Function(int)>('GetSysColorBrush');
final _getSystemMetrics =
    _user32.lookupFunction<Int32 Function(Int32), int Function(int)>('GetSystemMetrics');
final _getDC =
    _user32.lookupFunction<IntPtr Function(IntPtr), int Function(int)>('GetDC');
final _releaseDC = _user32.lookupFunction<
    Int32 Function(IntPtr, IntPtr),
    int Function(int, int)>('ReleaseDC');
final _loadIcon = _user32.lookupFunction<
    IntPtr Function(IntPtr, Pointer<Uint16>),
    int Function(int, Pointer<Uint16>)>('LoadIconW');
final _loadCursor = _user32.lookupFunction<
    IntPtr Function(IntPtr, Pointer<Uint16>),
    int Function(int, Pointer<Uint16>)>('LoadCursorW');
final _getStockObject =
    _gdi32.lookupFunction<IntPtr Function(Int32), int Function(int)>('GetStockObject');
final _getDeviceCaps =
    _gdi32.lookupFunction<Int32 Function(IntPtr, Int32), int Function(int, int)>(
        'GetDeviceCaps');
final _deleteObject =
    _gdi32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('DeleteObject');
final _createFont = _gdi32.lookupFunction<
    IntPtr Function(Int32, Int32, Int32, Int32, Int32, Uint32, Uint32, Uint32, Uint32,
        Uint32, Uint32, Uint32, Uint32, Pointer<Uint16>),
    int Function(int, int, int, int, int, int, int, int, int, int, int, int, int,
        Pointer<Uint16>)>('CreateFontW');
final _initCommonControlsEx = _comctl32.lookupFunction<
    Int32 Function(Pointer<_InitCommonControlsEx>),
    int Function(Pointer<_InitCommonControlsEx>)>('InitCommonControlsEx');
final _getModuleHandle = _kernel32.lookupFunction<
    IntPtr Function(Pointer<Uint16>),
    int Function(Pointer<Uint16>)>('GetModuleHandleW');

Pointer<T> _alloc<T extends NativeType>(int bytes) =>
    _callocNative(1, bytes).cast<T>();

void _free(Pointer<NativeType> pointer) => _freeNative(pointer.cast());

Pointer<Uint16> _toWide(String value) {
  final units = value.codeUnits;
  final pointer = _alloc<Uint16>((units.length + 1) * 2);
  for (var i = 0; i < units.length; i++) {
    pointer[i] = units[i];
  }
  pointer[units.length] = 0;
  return pointer;
}
