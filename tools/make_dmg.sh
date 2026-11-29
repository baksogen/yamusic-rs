#!/bin/bash
# Собирает universal .app (через tools/make_app.sh), затем упаковывает его в .dmg:
# том с приложением и симлинком /Applications, чтобы установка была перетаскиванием.
# Использование: tools/make_dmg.sh
# Подпись и нотаризация (без переменных — ad-hoc, без нотаризации):
#   SIGN_ID="Developer ID Application: …" — подпись .app и .dmg;
#   NOTARY_PROFILE=<профиль> — нотаризация через профиль из notarytool store-credentials (локально);
#   или NOTARY_KEY=<путь к .p8> NOTARY_KEY_ID=… NOTARY_ISSUER=… — через ключ App Store Connect API (CI).
set -euo pipefail
cd "$(dirname "$0")/.."

# Собираем universal .app и упаковываем его в .dmg.
MACOS_UNIVERSAL=1 tools/make_app.sh

VERSION=$(grep -m1 '^version' Cargo.toml | cut -d'"' -f2)
# Имя берём из того же места, что и make_app.sh, — из build.rs.
NAME=$(sed -n 's/^const APP_NAME: &str = "\(.*\)";/\1/p' build.rs)
APP="target/release/$NAME.app"
DMG="target/release/yamusic-rs-$VERSION.dmg"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT

# Печать бандла проверяем до упаковки: иначе Gatekeeper скажет «damaged» уже у пользователя.
if ! codesign --verify --strict "$APP" 2>/dev/null; then
  echo "Подпись $APP недействительна — пересоберите его: tools/make_app.sh" >&2
  exit 1
fi

cp -R "$APP" "$STAGE/"
# Симлинк, чтобы приложение перетаскивалось в «Программы» прямо из окна тома.
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "$NAME" -srcfolder "$STAGE" \
  -fs HFS+ -format UDZO -ov -quiet "$DMG"

if [ "${SIGN_ID:--}" != "-" ]; then
  codesign --force --timestamp --sign "$SIGN_ID" "$DMG"
  if [ -n "${NOTARY_PROFILE:-}" ]; then
    NOTARY=(--keychain-profile "$NOTARY_PROFILE")
  elif [ -n "${NOTARY_KEY_ID:-}" ]; then
    NOTARY=(--key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER")
  fi
  if [ -n "${NOTARY+x}" ]; then
    # Нотаризуем .dmg целиком: Apple проверяет и вложенный .app. Причины отказа: xcrun notarytool log <id>.
    xcrun notarytool submit "$DMG" "${NOTARY[@]}" --wait
    # stapler упадёт, если Apple не выдала тикет, — так отказ нотаризации роняет сборку.
    xcrun stapler staple "$DMG"
    spctl --assess --type open --context context:primary-signature -v "$DMG"
  fi
fi
echo "Готово: $DMG"
