import 'package:banmaku/services/catalog_service_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('custom origins must be bounded HTTPS origins without secrets', () {
    expect(
      CatalogServiceSettings.parseOrigin(' https://catalog.test/ '),
      'https://catalog.test',
    );
    for (final address in [
      'http://catalog.test',
      'https://u:p@catalog.test',
      'https://catalog.test/api',
      'https://catalog.test?token=x',
      'https://catalog.test#token',
      'https://',
      'https://catalog.test:0',
      'https://@catalog.test',
      'https://a..b',
      'https://catalog_test',
    ]) {
      expect(
        CatalogServiceSettings.parseOrigin(address),
        isNull,
        reason: address,
      );
    }
  });
  test(
    'saved services reload normalized and retain default fallbacks',
    () async {
      await CatalogServiceSettings.save(
        const CatalogServiceSettings(
          customApiOrigin: 'https://api.custom.test/',
          customImageOrigin: 'https://img.custom.test',
        ),
      );
      CatalogServiceSettings.current.value = const CatalogServiceSettings();
      await CatalogServiceSettings.load();
      expect(CatalogServiceSettings.current.value.apiOrigins, [
        'https://api.custom.test',
        ...CatalogServiceSettings.defaultApiOrigins,
      ]);
      expect(
        CatalogServiceSettings.current.value.imageOrigins.first,
        'https://img.custom.test',
      );
    },
  );
  test('invalid config cannot replace last valid config', () async {
    await CatalogServiceSettings.save(
      const CatalogServiceSettings(customApiOrigin: 'https://valid.test'),
    );
    await expectLater(
      CatalogServiceSettings.save(
        const CatalogServiceSettings(
          customApiOrigin: 'https://user:secret@invalid.test',
        ),
      ),
      throwsFormatException,
    );
    expect(
      CatalogServiceSettings.current.value.customApiOrigin,
      'https://valid.test',
    );
  });
}
