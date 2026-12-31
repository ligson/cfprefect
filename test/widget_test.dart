import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:cfprefect/main.dart';

void main() {
  testWidgets('Home exposes local diagnostics and scan', (tester) async {
    await tester.pumpWidget(const MyApp());
    expect(find.byTooltip('本机线路实测并上报'), findsOneWidget);
    expect(find.byIcon(Icons.network_check), findsOneWidget);
    expect(find.text('优选 IP'), findsOneWidget);
  });
}
