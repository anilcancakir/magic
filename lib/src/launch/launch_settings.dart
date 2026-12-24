/// A settings screen `Launch.settings` can open.
enum LaunchSettings {
  /// This app's own page: permissions, notifications and the rest.
  app,

  /// Wi-Fi and mobile data. Android has a screen for it; iOS has no public way
  /// there, so this opens the app's own page, which holds its mobile data
  /// switch.
  connection,
}
