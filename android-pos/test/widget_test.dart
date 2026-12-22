import 'package:flutter_test/flutter_test.dart';
import 'package:dimsumtown_pos/main.dart';

void main() {
  testWidgets('DIMSUMTOWN POS renders its home screen', (tester) async {
    await tester.pumpWidget(const DimsumtownApp());
    expect(find.text('DIMSUMTOWN'), findsOneWidget);
    expect(find.text('POINT OF SALE'), findsOneWidget);
  });
}
