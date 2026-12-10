import 'package:flutter_test/flutter_test.dart';
import 'package:fajr_mobile/main.dart';

void main() {
  testWidgets('FajrApp boots cleanly to RTL Arabic Login screen', (tester) async {
    await tester.pumpWidget(const FajrApp());
    expect(find.text('رجال الفجر'), findsOneWidget);
  });
}
