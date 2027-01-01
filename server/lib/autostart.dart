/// Windows 开机自启动：当前用户注册表 Run 项。
///
/// 只写 `HKCU\Software\Microsoft\Windows\CurrentVersion\Run`，不需要管理员
/// 权限。值名固定为 `PAVL Server`，数据是带引号的当前 exe 路径；换目录后
/// 再次应用会覆盖成新路径。非 Windows 平台不支持（返回错误说明）。
library;

import 'dart:ffi';
import 'dart:io';

/// 注册表 Run 项里使用的值名。
const String autoStartValueName = 'PAVL Server';

const String _runKey = r'Software\Microsoft\Windows\CurrentVersion\Run';
const int _hkeyCurrentUser = 0x80000001;
const int _keyQueryValue = 0x0001;
const int _keySetValue = 0x0002;
const int _regSz = 1;
const int _errorFileNotFound = 2;

/// 当前平台是否支持开机自启动。
bool get autoStartSupported => Platform.isWindows;

/// 由 exe 路径生成注册表里登记的启动命令。
String autoStartCommand({String? executable}) {
  final path = executable ?? Platform.resolvedExecutable;
  return '"$path"';
}

/// 读取注册表 Run 项里我们登记的启动命令；没有或失败返回 null。
String? readAutoStartCommand() {
  if (!Platform.isWindows) return null;
  final subKey = _toWide(_runKey);
  final valueName = _toWide(autoStartValueName);
  final key = _allocHandle();
  try {
    final openResult =
        _regOpenKeyEx(_hkeyCurrentUser, subKey, 0, _keyQueryValue, key);
    if (openResult != 0 || key.value == 0) return null;
    final hkey = key.value;
    try {
      final size = _allocUint32(1);
      final buffer = _allocBytes(4096);
      try {
        size.value = 4096;
        final result =
            _regQueryValueEx(hkey, valueName, nullptr, nullptr, buffer, size);
        if (result != 0) return null;
        final units = <int>[];
        final wide = buffer.cast<Uint16>();
        final count = size.value ~/ 2;
        for (var i = 0; i < count; i++) {
          final unit = wide[i];
          if (unit == 0) break;
          units.add(unit);
        }
        return String.fromCharCodes(units);
      } finally {
        _release(size.cast());
        _release(buffer.cast());
      }
    } finally {
      _regCloseKey(hkey);
    }
  } finally {
    _release(key.cast());
    _release(valueName.cast());
    _release(subKey.cast());
  }
}

/// 应用开机自启动开关：成功返回 null，失败返回错误说明。
String? applyAutoStart(bool enabled, {String? executable}) {
  if (!Platform.isWindows) return '仅 Windows 支持开机自启动';
  if (enabled) {
    final path = executable ?? Platform.resolvedExecutable;
    return _writeAutoStart('"$path"');
  }
  return _deleteAutoStart();
}

String? _writeAutoStart(String command) {
  final subKey = _toWide(_runKey);
  final valueName = _toWide(autoStartValueName);
  final data = _toWide(command);
  final key = _allocHandle();
  try {
    final createResult = _regCreateKeyEx(_hkeyCurrentUser, subKey, 0, nullptr, 0,
        _keySetValue, nullptr, key, nullptr);
    if (createResult != 0) {
      return '无法打开开机启动注册表项（错误码 $createResult）';
    }
    final hkey = key.value;
    try {
      final bytes = (command.length + 1) * 2;
      final setResult =
          _regSetValueEx(hkey, valueName, 0, _regSz, data.cast<Uint8>(), bytes);
      if (setResult != 0) {
        return '写入开机启动项失败（错误码 $setResult）';
      }
      return null;
    } finally {
      _regCloseKey(hkey);
    }
  } finally {
    _release(key.cast());
    _release(data.cast());
    _release(valueName.cast());
    _release(subKey.cast());
  }
}

String? _deleteAutoStart() {
  final subKey = _toWide(_runKey);
  final valueName = _toWide(autoStartValueName);
  final key = _allocHandle();
  try {
    final openResult =
        _regOpenKeyEx(_hkeyCurrentUser, subKey, 0, _keySetValue, key);
    if (openResult != 0) {
      if (openResult == _errorFileNotFound) return null;
      return '无法打开开机启动注册表项（错误码 $openResult）';
    }
    final hkey = key.value;
    try {
      final result = _regDeleteValue(hkey, valueName);
      if (result == 0 || result == _errorFileNotFound) return null;
      return '删除开机启动项失败（错误码 $result）';
    } finally {
      _regCloseKey(hkey);
    }
  } finally {
    _release(key.cast());
    _release(valueName.cast());
    _release(subKey.cast());
  }
}

// ---------------------------------------------------------------------------
// Win32 / msvcrt 绑定
// ---------------------------------------------------------------------------
final DynamicLibrary _advapi32 = DynamicLibrary.open('advapi32.dll');
final DynamicLibrary _msvcrt = DynamicLibrary.open('msvcrt.dll');

final _callocNative = _msvcrt.lookupFunction<
    Pointer<Void> Function(UintPtr, UintPtr),
    Pointer<Void> Function(int, int)>('calloc');
final _freeNative = _msvcrt.lookupFunction<Void Function(Pointer<Void>),
    void Function(Pointer<Void>)>('free');

final _regOpenKeyEx = _advapi32.lookupFunction<
    Int32 Function(IntPtr, Pointer<Uint16>, Uint32, Uint32, Pointer<IntPtr>),
    int Function(int, Pointer<Uint16>, int, int,
        Pointer<IntPtr>)>('RegOpenKeyExW');

final _regCreateKeyEx = _advapi32.lookupFunction<
    Int32 Function(
        IntPtr,
        Pointer<Uint16>,
        Uint32,
        Pointer<Uint16>,
        Uint32,
        Uint32,
        Pointer<Void>,
        Pointer<IntPtr>,
        Pointer<Uint32>),
    int Function(
        int,
        Pointer<Uint16>,
        int,
        Pointer<Uint16>,
        int,
        int,
        Pointer<Void>,
        Pointer<IntPtr>,
        Pointer<Uint32>)>('RegCreateKeyExW');

final _regSetValueEx = _advapi32.lookupFunction<
    Int32 Function(
        IntPtr, Pointer<Uint16>, Uint32, Uint32, Pointer<Uint8>, Uint32),
    int Function(int, Pointer<Uint16>, int, int, Pointer<Uint8>,
        int)>('RegSetValueExW');

final _regDeleteValue = _advapi32.lookupFunction<
    Int32 Function(IntPtr, Pointer<Uint16>),
    int Function(int, Pointer<Uint16>)>('RegDeleteValueW');

final _regQueryValueEx = _advapi32.lookupFunction<
    Int32 Function(IntPtr, Pointer<Uint16>, Pointer<Uint32>, Pointer<Uint32>,
        Pointer<Uint8>, Pointer<Uint32>),
    int Function(
        int,
        Pointer<Uint16>,
        Pointer<Uint32>,
        Pointer<Uint32>,
        Pointer<Uint8>,
        Pointer<Uint32>)>('RegQueryValueExW');

final _regCloseKey = _advapi32.lookupFunction<
    Int32 Function(IntPtr), int Function(int)>('RegCloseKey');

Pointer<IntPtr> _allocHandle() =>
    _callocNative(1, sizeOf<IntPtr>()).cast<IntPtr>();

Pointer<Uint32> _allocUint32(int count) =>
    _callocNative(count, sizeOf<Uint32>()).cast<Uint32>();

Pointer<Uint8> _allocBytes(int count) =>
    _callocNative(count, 1).cast<Uint8>();

void _release(Pointer<NativeType> pointer) => _freeNative(pointer.cast());

Pointer<Uint16> _toWide(String value) {
  final units = value.codeUnits;
  final pointer = _callocNative(units.length + 1, 2).cast<Uint16>();
  for (var i = 0; i < units.length; i++) {
    pointer[i] = units[i];
  }
  pointer[units.length] = 0;
  return pointer;
}