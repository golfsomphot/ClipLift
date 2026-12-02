import 'package:flutter/material.dart';
import 'package:flutter_gen/gen_l10n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cliplift/features/video_enhance/presentation/widgets/compare_slider.dart';

void main() {
  testWidgets('drag moves the divider; semantics exposes value', (tester) async {
    final handle = tester.ensureSemantics();
    var split = 0.5;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: StatefulBuilder(
        builder: (context, setState) => SizedBox(
          width: 400,
          height: 300,
          child: CompareSlider(
            before: const ColoredBox(color: Colors.red),
            after: const ColoredBox(color: Colors.blue),
            split: split,
            onChanged: (v) => setState(() => split = v),
          ),
        ),
      ),
    ));
    expect(find.text('Original'), findsOneWidget);
    expect(find.text('After'), findsOneWidget);
    final topLeft = tester.getTopLeft(find.byType(CompareSlider));
    await tester.dragFrom(topLeft + const Offset(200, 150), const Offset(-100, 0));
    await tester.pump();
    expect(split, lessThan(0.5));
    final semantics =
        tester.widget<Semantics>(find.byWidgetPredicate((w) => w is Semantics && (w.properties.slider ?? false)));
    expect(semantics.properties.label, 'Original / After');
    expect(semantics.properties.value, '${(split * 100).round()}%');
    expect(semantics.properties.onIncrease, isNotNull);
    handle.dispose();
  });
}
