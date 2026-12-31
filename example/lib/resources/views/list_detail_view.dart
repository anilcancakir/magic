import 'dart:async';

import 'package:magic/magic.dart';
import 'package:material_ui/material_ui.dart';

/// Counts the seconds a list is on screen.
class ListTimerController extends MagicController {
  static ListTimerController get instance =>
      Magic.findOrPut(ListTimerController.new);

  Timer? _timer;

  int _seconds = 0;

  /// How long the list has been on screen.
  int get seconds => _seconds;

  /// Whether the count is running.
  bool get isRunning => _timer != null;

  /// Count from zero.
  void restart() {
    _seconds = 0;
    resume();
  }

  /// Go on counting.
  void resume() {
    _timer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      _seconds++;
      refreshUI();
    });
  }

  /// Stop counting and keep the count.
  void pause() {
    _timer?.cancel();
    _timer = null;
  }
}

/// The `/lists/:id` page.
///
/// The other tab keeps this page mounted beneath it, so its timer would go on.
/// [MagicStatefulViewState.onCovered] and `onUncovered` stop it there and take
/// it up again.
class ListDetailView extends MagicStatefulView<ListTimerController> {
  /// Creates the [ListDetailView] of the list [id].
  ListDetailView({super.key, required this.id}) {
    ListTimerController.instance;
  }

  /// The number of the list.
  final String id;

  @override
  State<ListDetailView> createState() => _ListDetailViewState();
}

class _ListDetailViewState
    extends MagicStatefulViewState<ListTimerController, ListDetailView> {
  @override
  void onInit() => controller.restart();

  @override
  void onCovered() => controller.pause();

  @override
  void onUncovered() => controller.resume();

  @override
  void onClose() => controller.pause();

  @override
  Widget build(BuildContext context) => WDiv(
    className: 'w-full h-full flex flex-col items-center justify-center p-6',
    children: [
      WText(
        'This is list ${widget.id}',
        className: 'text-sm text-gray-900 dark:text-white',
      ),
      WText(
        'On screen for ${controller.seconds} s',
        className: 'text-sm text-gray-500 dark:text-gray-400',
      ),
      WButton(
        onTap: () => MagicRoute.to('/history'),
        className: 'px-4 py-2 rounded-lg',
        child: WText(
          'Open the history',
          className: 'text-sm font-medium text-primary',
        ),
      ),
    ],
  );
}
