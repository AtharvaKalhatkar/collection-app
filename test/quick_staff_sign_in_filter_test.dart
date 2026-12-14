import 'package:daily_collection_app/utils/marathi_search_helper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Satish account names match despite Marathi spelling variations', () {
    expect(
      MarathiSearchHelper.matches('सती\u200Dश प्रॉव्हिजन स्टोअर्स', 'satish'),
      isTrue,
    );
    expect(
      MarathiSearchHelper.matches('Satish Provision Stores', 'satish'),
      isTrue,
    );
    expect(MarathiSearchHelper.matches('Manas Sales', 'satish'), isFalse);
  });
}
