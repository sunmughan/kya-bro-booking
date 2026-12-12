# test/fonts

Test-only fonts, NOT shipped in the APK (not declared in pubspec).

- Roboto-Regular.ttf / Roboto-Bold.ttf: the app's default Material font.
- MaterialIcons-subset.otf: 6-glyph subset (chevron_right, email_outlined,
  error_outline, facebook, login, phone_outlined), built with fonttools
  from the Flutter SDK's MaterialIcons-Regular.otf.

Purpose: regenerating the reference screenshots in test/goldens with real
text and icons instead of flutter_test's Ahem placeholder blocks. The
golden tests were converted to structural assertions because exact-pixel
comparison drifts ~0.15% between machines (CI runner vs local VM) and
fails CI for no real defect; the PNGs remain as the human-verified
visual record.
