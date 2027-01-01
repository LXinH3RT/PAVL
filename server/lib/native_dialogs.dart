/// 启动时用的原生对话框。
///
/// 托盘模式下没有控制台，任何提示都只能靠 MessageBox 或文件夹选择框。
/// 这里用 comdlg32/shell32 的 `SHBrowseForFolderW`，比自绘窗口省事，
/// 也是 Windows 上最符合习惯的「选一个文件夹」交互。
library;

import 'dart:ffi';
import 'dart:io';

// 文本输入框对话框的界面文案与状态（顶层，供 FFI 回调访问）。
// 每次 askText 都在独立 isolate 中执行（或同一线程顺序调用），不会并发。
String? _textDialogResult;
String _textDialogInitial = '';
const int _textEditId = 101;

/// 弹文件夹选择框，返回选中的绝对路径；用户取消时返回 null。
String? pickFolder({String title = '选择要共享的视频文件夹'}) {
  if (!Platform.isWindows) return null;

  // SHBrowseForFolder 走 shell 的 COM 组件，必须先初始化成 STA。
  final hr = _coInitializeEx(nullptr, _coinitApartmentThreaded);
  final needsUninit = hr >= 0;
  try {
    final titleWide = _toWide(title);
    final displayName = _calloc(512, 2).cast<Uint16>();
    final browse = _calloc(1, sizeOf<_BrowseInfo>());

    final info = browse.cast<_BrowseInfo>().ref;
    info.hwndOwner = 0;
    info.pidlRoot = nullptr;
    info.pszDisplayName = displayName;
    info.lpszTitle = titleWide;
    info.ulFlags = _bifReturnOnlyFsDirs | _bifNewDialogStyle | _bifEditBox;
    info.lpfn = nullptr;
    info.lParam = 0;
    info.iImage = 0;

    final pidl = _shBrowseForFolder(browse.cast<_BrowseInfo>());
    // 无论成功与否，BROWSEINFO 与标题都要释放。
    _free(browse.cast());
    _free(displayName.cast());
    _free(titleWide.cast());
    if (pidl == nullptr) return null;

    try {
      final buffer = _calloc(1024, 2).cast<Uint16>();
      try {
        if (_shGetPathFromIdList(pidl, buffer) == 0) return null;
        return _fromWide(buffer);
      } finally {
        _free(buffer.cast());
      }
    } finally {
      _coTaskMemFree(pidl);
    }
  } finally {
    if (needsUninit) _coUninitialize();
  }
}

/// 弹一个「是 / 否」确认框，用户点「是」返回 true，其它情况返回 false。
bool askConfirm(String text, {String caption = 'PAVL', bool isWarning = false}) {
  if (!Platform.isWindows) return false;
  final textWide = _toWide(text);
  final captionWide = _toWide(caption);
  try {
    final result = _messageBox(
      0,
      textWide,
      captionWide,
      _mbYesno | (isWarning ? _mbIconWarning : _mbIconQuestion),
    );
    return result == _idYes;
  } finally {
    _free(textWide.cast());
    _free(captionWide.cast());
  }
}

/// 弹一个提示框。托盘模式下这是唯一能告诉用户「哪里出错了」的手段。
void showMessage(String text, {String caption = 'PAVL', bool isError = false}) {
  if (!Platform.isWindows) return;
  final textWide = _toWide(text);
  final captionWide = _toWide(caption);
  try {
    _messageBox(
      0,
      textWide,
      captionWide,
      _mbOk | (isError ? _mbIconError : _mbIconInformation),
    );
  } finally {
    _free(textWide.cast());
    _free(captionWide.cast());
  }
}

/// 弹一个单行文本输入框，返回用户输入的文字；取消或失败返回 null。
///
/// Win32 没有现成的 InputBox，用 `DialogBoxIndirectParamW` + 内存里的
/// DLGTEMPLATE 现场拼一个「提示文字 + 输入框 + 确定/取消」的小对话框。
/// 调用会阻塞当前线程直到用户关闭对话框，托盘模式下必须放到独立 isolate。
String? askText({
  required String title,
  required String prompt,
  String initial = '',
}) {
  if (!Platform.isWindows) return null;
  _textDialogResult = null;
  _textDialogInitial = initial;
  final template = _buildTextDialogTemplate(
    title: title,
    prompt: prompt,
    initial: initial,
  );
  final buffer = _calloc(template.length, 1).cast<Uint8>();
  for (var i = 0; i < template.length; i++) {
    buffer[i] = template[i];
  }
  final callable = NativeCallable<
      IntPtr Function(IntPtr, Uint32, UintPtr, IntPtr)>.isolateLocal(
    _textDialogProc,
    exceptionalReturn: 0,
  );
  try {
    final module = _getModuleHandle(nullptr);
    _dialogBoxIndirectParam(
      module,
      buffer,
      0,
      callable.nativeFunction,
      0,
    );
    return _textDialogResult;
  } finally {
    callable.close();
    _free(buffer.cast());
  }
}

/// 对话框过程：初始化时填入初始值，确定时读回编辑框内容。
int _textDialogProc(int hwnd, int msg, int wParam, int lParam) {
  const wmInitDialog = 0x0110;
  const wmCommand = 0x0111;
  const wmClose = 0x0010;
  const idOk = 1;
  const idCancel = 2;
  if (msg == wmInitDialog) {
    final initialWide = _toWide(_textDialogInitial);
    try {
      _setDlgItemText(hwnd, _textEditId, initialWide);
    } finally {
      _free(initialWide.cast());
    }
    return 1;
  }
  if (msg == wmCommand) {
    final id = wParam & 0xFFFF;
    if (id == idOk) {
      final buffer = _calloc(256, 2).cast<Uint16>();
      try {
        final length = _getDlgItemText(hwnd, _textEditId, buffer, 255);
        _textDialogResult = _fromWideLength(buffer, length);
      } finally {
        _free(buffer.cast());
      }
      _endDialog(hwnd, idOk);
      return 1;
    }
    if (id == idCancel) {
      _textDialogResult = null;
      _endDialog(hwnd, idCancel);
      return 1;
    }
  }
  if (msg == wmClose) {
    _textDialogResult = null;
    _endDialog(hwnd, 0);
    return 1;
  }
  return 0;
}

/// 拼一个内存里的 DLGTEMPLATE：提示文字 + 单行输入框 + 确定/取消。
List<int> _buildTextDialogTemplate({
  required String title,
  required String prompt,
  required String initial,
}) {
  final bytes = <int>[];
  void word(int value) {
    bytes.add(value & 0xFF);
    bytes.add((value >> 8) & 0xFF);
  }

  void dword(int value) {
    word(value & 0xFFFF);
    word((value >> 16) & 0xFFFF);
  }

  void text(String value) {
    for (final unit in value.codeUnits) {
      word(unit);
    }
    word(0);
  }

  void align() {
    while (bytes.length % 4 != 0) {
      bytes.add(0);
    }
  }

  const wsPopup = 0x80000000;
  const wsCaption = 0x00C00000;
  const wsSysMenu = 0x00080000;
  const wsVisible = 0x10000000;
  const wsChild = 0x40000000;
  const wsBorder = 0x00800000;
  const wsTabStop = 0x00010000;
  const dsModalFrame = 0x00000080;
  const dsCenter = 0x00000800;
  const esAutoHScroll = 0x0080;
  const esNumber = 0x2000;
  const bsDefPushButton = 0x00000001;
  const bsPushButton = 0x00000000;
  const staticClass = 0x0082;
  const editClass = 0x0081;
  const buttonClass = 0x0080;

  // DLGTEMPLATE 头：style / exstyle / 控件数 / 位置尺寸（对话框单位）。
  dword(wsPopup | wsCaption | wsSysMenu | dsModalFrame | dsCenter | wsVisible);
  dword(0);
  word(4);
  word(10);
  word(10);
  word(240);
  word(104);
  // 菜单与窗口类都缺省为 0，随后紧跟对话框标题（标题必须在项目数组之前）。
  word(0);
  word(0);
  text(title);

  void item({
    required int style,
    required int id,
    required int x,
    required int y,
    required int cx,
    required int cy,
    required int classOrdinal,
    required String caption,
  }) {
    align();
    dword(style);
    dword(0);
    word(x);
    word(y);
    word(cx);
    word(cy);
    word(id);
    word(0xFFFF);
    word(classOrdinal);
    text(caption);
    word(0); // 附加创建数据长度
  }

  item(
    style: wsChild | wsVisible,
    id: 100,
    x: 10,
    y: 10,
    cx: 220,
    cy: 26,
    classOrdinal: staticClass,
    caption: prompt,
  );
  item(
    style: wsChild | wsVisible | wsBorder | wsTabStop | esAutoHScroll | esNumber,
    id: _textEditId,
    x: 10,
    y: 42,
    cx: 220,
    cy: 14,
    classOrdinal: editClass,
    caption: initial,
  );
  item(
    style: wsChild | wsVisible | wsTabStop | bsDefPushButton,
    id: 1,
    x: 128,
    y: 70,
    cx: 48,
    cy: 14,
    classOrdinal: buttonClass,
    caption: '确定',
  );
  item(
    style: wsChild | wsVisible | wsTabStop | bsPushButton,
    id: 2,
    x: 182,
    y: 70,
    cx: 48,
    cy: 14,
    classOrdinal: buttonClass,
    caption: '取消',
  );
  return bytes;
}

// ---------------------------------------------------------------------------
// Win32 绑定
// ---------------------------------------------------------------------------
const int _coinitApartmentThreaded = 0x2;

const int _bifReturnOnlyFsDirs = 0x00000001;
const int _bifEditBox = 0x00000010;
const int _bifNewDialogStyle = 0x00000040;

const int _mbOk = 0x00000000;
const int _mbYesno = 0x00000004;
const int _idYes = 6;
const int _mbIconQuestion = 0x00000020;
const int _mbIconWarning = 0x00000030;
const int _mbIconError = 0x00000010;
const int _mbIconInformation = 0x00000040;

final class _BrowseInfo extends Struct {
  @IntPtr()
  external int hwndOwner;

  external Pointer<Void> pidlRoot;

  external Pointer<Uint16> pszDisplayName;

  external Pointer<Uint16> lpszTitle;

  @Uint32()
  external int ulFlags;

  external Pointer<Void> lpfn;

  @IntPtr()
  external int lParam;

  @Int32()
  external int iImage;
}

final DynamicLibrary _msvcrt = DynamicLibrary.open('msvcrt.dll');
final DynamicLibrary _user32 = DynamicLibrary.open('user32.dll');
final DynamicLibrary _shell32 = DynamicLibrary.open('shell32.dll');
final DynamicLibrary _ole32 = DynamicLibrary.open('ole32.dll');
final DynamicLibrary _kernel32 = DynamicLibrary.open('kernel32.dll');

final _callocNative = _msvcrt.lookupFunction<
    Pointer<Void> Function(UintPtr, UintPtr),
    Pointer<Void> Function(int, int)>('calloc');
final _freeNative = _msvcrt.lookupFunction<Void Function(Pointer<Void>),
    void Function(Pointer<Void>)>('free');

final _coInitializeEx = _ole32.lookupFunction<
    Int32 Function(Pointer<Void>, Uint32),
    int Function(Pointer<Void>, int)>('CoInitializeEx');
final _coUninitialize =
    _ole32.lookupFunction<Void Function(), void Function()>('CoUninitialize');
final _coTaskMemFree = _ole32.lookupFunction<Void Function(Pointer<Void>),
    void Function(Pointer<Void>)>('CoTaskMemFree');

final _shBrowseForFolder = _shell32.lookupFunction<
    Pointer<Void> Function(Pointer<_BrowseInfo>),
    Pointer<Void> Function(Pointer<_BrowseInfo>)>('SHBrowseForFolderW');
final _shGetPathFromIdList = _shell32.lookupFunction<
    Int32 Function(Pointer<Void>, Pointer<Uint16>),
    int Function(Pointer<Void>, Pointer<Uint16>)>('SHGetPathFromIDListW');

final _messageBox = _user32.lookupFunction<
    Int32 Function(IntPtr, Pointer<Uint16>, Pointer<Uint16>, Uint32),
    int Function(int, Pointer<Uint16>, Pointer<Uint16>, int)>('MessageBoxW');

final _getModuleHandle = _kernel32.lookupFunction<
    IntPtr Function(Pointer<Uint16>),
    int Function(Pointer<Uint16>)>('GetModuleHandleW');

final _dialogBoxIndirectParam = _user32.lookupFunction<
    IntPtr Function(
        IntPtr,
        Pointer<Uint8>,
        IntPtr,
        Pointer<NativeFunction<IntPtr Function(IntPtr, Uint32, UintPtr, IntPtr)>>,
        IntPtr),
    int Function(
        int,
        Pointer<Uint8>,
        int,
        Pointer<NativeFunction<IntPtr Function(IntPtr, Uint32, UintPtr, IntPtr)>>,
        int)>('DialogBoxIndirectParamW');

final _setDlgItemText = _user32.lookupFunction<
    Int32 Function(IntPtr, Int32, Pointer<Uint16>),
    int Function(int, int, Pointer<Uint16>)>('SetDlgItemTextW');

final _getDlgItemText = _user32.lookupFunction<
    Uint32 Function(IntPtr, Int32, Pointer<Uint16>, Int32),
    int Function(int, int, Pointer<Uint16>, int)>('GetDlgItemTextW');

final _endDialog = _user32.lookupFunction<
    Int32 Function(IntPtr, IntPtr),
    int Function(int, int)>('EndDialog');

Pointer<Void> _calloc(int count, int size) => _callocNative(count, size);

void _free(Pointer<NativeType> pointer) => _freeNative(pointer.cast());

Pointer<Uint16> _toWide(String value) {
  final units = value.codeUnits;
  final pointer = _calloc(units.length + 1, 2).cast<Uint16>();
  for (var i = 0; i < units.length; i++) {
    pointer[i] = units[i];
  }
  pointer[units.length] = 0;
  return pointer;
}

String _fromWide(Pointer<Uint16> pointer) {
  final units = <int>[];
  for (var i = 0;; i++) {
    final unit = pointer[i];
    if (unit == 0) break;
    units.add(unit);
  }
  return String.fromCharCodes(units);
}

String _fromWideLength(Pointer<Uint16> pointer, int length) {
  final units = <int>[];
  for (var i = 0; i < length; i++) {
    units.add(pointer[i]);
  }
  return String.fromCharCodes(units);
}
