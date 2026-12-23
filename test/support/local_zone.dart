import 'dart:convert';
import 'dart:ffi';

/// Moves the local zone of this test process to [zone].
///
/// `flutter test` runs each file in a process of its own, so no other file sees
/// it. Without it the local cases would prove nothing on a machine whose zone
/// has no clock changes.
void useLocalZone(String zone) {
  final DynamicLibrary libc = DynamicLibrary.process();
  final malloc = libc
      .lookupFunction<
        Pointer<Uint8> Function(Size),
        Pointer<Uint8> Function(int)
      >('malloc');
  final free = libc
      .lookupFunction<
        Void Function(Pointer<Uint8>),
        void Function(Pointer<Uint8>)
      >('free');
  final setenv = libc
      .lookupFunction<
        Int Function(Pointer<Uint8>, Pointer<Uint8>, Int),
        int Function(Pointer<Uint8>, Pointer<Uint8>, int)
      >('setenv');
  final tzset = libc.lookupFunction<Void Function(), void Function()>('tzset');

  Pointer<Uint8> cString(String text) {
    final List<int> bytes = <int>[...utf8.encode(text), 0];
    final Pointer<Uint8> pointer = malloc(bytes.length);
    pointer.asTypedList(bytes.length).setAll(0, bytes);

    return pointer;
  }

  final Pointer<Uint8> name = cString('TZ');
  final Pointer<Uint8> value = cString(zone);
  setenv(name, value, 1);
  tzset();
  free(name);
  free(value);
}
