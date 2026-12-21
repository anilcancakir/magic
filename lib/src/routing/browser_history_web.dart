import 'package:web/web.dart' as web;

/// Steps the browser [steps] history entries back, as that many presses of
/// its Back button would, in one traversal.
///
/// The browser answers asynchronously with a single `popstate` for the entry
/// it lands on, which the engine hands the router as platform route
/// information.
const void Function(int steps) browserHistoryBack = _back;

void _back(int steps) => web.window.history.go(-steps);
