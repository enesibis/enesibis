# mobile-generator

`firma.json` + ikon → firmaya özel Android ve iOS WebView projesi.

```bash
pip install -r requirements.txt
python generator/generate.py clients/ornek/firma.json                  # android + ios
python generator/generate.py clients/ornek/firma.json --platform android --build
python generator/generate.py clients/ornek/firma.json --bump           # versiyon +1, sonra üret
```

Çıktı: `output/<clientKey>/{android,ios,store}` (git'e girmez).

## Akış
1. `schema.json` ile doğrulama + ek kontroller (https, baseUrl host'u allowedHosts'ta, ikon 1024x1024, push açıksa Firebase dosyaları var mı)
2. `templates/` kopyalanır, metin dosyalarında `{{PLACEHOLDER}}` ve `{{#if FEATURE_X}}…{{/if}}` blokları doldurulur
3. Android: `__PACKAGE_DIR__` klasörü paket yoluna taşınır, mipmap + adaptive ikonlar, Play Store 512 ikonu, google-services.json
4. iOS: AppIcon (1024, alfasız), GoogleService-Info.plist, tüm plist'ler parse edilerek doğrulanır
5. Son kontrol: çıktıda `{{`, `__PACKAGE_DIR__`, `com.b2bstore.template` kalmışsa hata

## Şablon kuralları
- Firmaya özel hiçbir değer şablonda sabit yazılmaz. Kullanılabilir placeholder'lar: `generator/common.py` → `build_values()`.
- Android kodu firmaya özel değeri yalnızca `BuildConfig`'ten okur; iOS kodu yalnızca `AppConfig.swift`'ten.
- Yeni bir firma ihtiyacı → `features` altına bayrak + şablonda `{{#if FEATURE_...}}` bloğu. Çıktıyı elle düzenlemeyin.

## Gerçek şablonları taşırken
Buradaki `templates/` küçük bir örnektir. `androidsourcecode` ve iOS projesi buraya taşınırken:
- Android paket klasörünü `app/src/main/java/__PACKAGE_DIR__/` yapın, `package` satırlarını `package {{PACKAGE_NAME}}` yapın
- Gradle wrapper'ı (`gradlew`, `gradle/wrapper/*`) ekleyin (`--build` için gerekli)
- iOS `project.pbxproj` içinde: `PRODUCT_BUNDLE_IDENTIFIER = {{IOS_BUNDLE_ID}};`, `DEVELOPMENT_TEAM = {{IOS_TEAM_ID}};`,
  `MARKETING_VERSION = {{IOS_VERSION}};`, `CURRENT_PROJECT_VERSION = {{IOS_BUILD}};`, `IPHONEOS_DEPLOYMENT_TARGET = {{IOS_DEPLOYMENT_TARGET}};`
- `LaunchScreen.storyboard` ve gerekiyorsa entitlements dosyasını ekleyin

## İmza
Keystore repoda tutulmaz. Android release build şu ortam değişkenlerini okur:
`B2B_KEYSTORE_PATH`, `B2B_KEYSTORE_PASSWORD`, `B2B_KEY_ALIAS`, `B2B_KEY_PASSWORD`.
Mevcut uygulamaların paket adı ve keystore'u **asla değişmemeli**.
