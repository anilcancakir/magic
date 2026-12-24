import 'dart:io';

/// Whether the running process is tvOS.
///
/// flutter-tvos reports `Platform.isIOS` and `TargetPlatform.iOS` for an Apple
/// TV, so the operating system name is the only thing that tells the two apart.
bool readIsTvOS() => Platform.operatingSystem == 'tvos';

/// Whether `flutter run -d flutter-tester` started the running process.
bool readIsFlutterTester() => isFlutterRunOnTester(
  Platform.resolvedExecutable,
  Platform.executableArguments,
);

/// Whether a process with this [executable] and these [arguments] is Flutter's
/// tester started by `flutter run`.
///
/// `flutter test` starts the same binary with the same `FLUTTER_TEST` variable,
/// but without `--run-forever`, which only the `flutter-tester` device passes.
/// The binary's name keeps out a desktop app that was handed the argument.
bool isFlutterRunOnTester(String executable, List<String> arguments) {
  final String name = Uri.file(executable).pathSegments.last;

  return (name == 'flutter_tester' || name == 'flutter_tester.exe') &&
      arguments.contains('--run-forever');
}
