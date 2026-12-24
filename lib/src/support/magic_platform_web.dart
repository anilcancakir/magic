/// A browser is never tvOS, whatever device it runs on.
bool readIsTvOS() => false;

/// Flutter's tester runs no browser.
bool readIsFlutterTester() => false;
