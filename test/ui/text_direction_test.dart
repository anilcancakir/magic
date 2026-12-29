import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:magic/magic.dart';

void main() {
  testWidgets('TextDirection beside the magic import is Flutter\'s', (
    WidgetTester tester,
  ) async {
    late bool isRtl;

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.rtl,
        child: Builder(
          builder: (BuildContext context) {
            isRtl = Directionality.of(context) == TextDirection.rtl;

            return Text(Str.upper(isRtl ? 'rtl' : 'ltr'));
          },
        ),
      ),
    );

    expect(find.text('RTL'), findsOneWidget);
  });
}
