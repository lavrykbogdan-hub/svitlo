#!/bin/zsh
# Встановлює «Світло» — графік відключень світла в рядку меню Mac.
#
#   curl -fsSL https://raw.githubusercontent.com/lavrykbogdan-hub/svitlo/main/install.sh | zsh
#
# Що робить скрипт:
#   1. завантажує svitlo.applescript з цього репозиторію;
#   2. збирає з нього ~/Applications/Світло.app (osacompile) і підписує локально;
#   3. додає LaunchAgent, щоб «Світло» запускалось після перезавантаження
#      і перезапускалось після збою.
# Пароль адміністратора не потрібен, системні папки не змінюються.
# Видалити: меню ⚡ → «Видалити «Світло»…» або uninstall.sh.

VERSION=1.3
REPO=https://raw.githubusercontent.com/lavrykbogdan-hub/svitlo/main
APP="$HOME/Applications/Світло.app"
OLD_APP="$HOME/Applications/Svitlo.app"
ID=ua.family.svitlo
AGENT="$HOME/Library/LaunchAgents/$ID.plist"
LOG="$HOME/Library/Logs/Svitlo-install.log"
GUI="gui/$(id -u)"

fail() {
	echo "❌ Не вдалося на кроці «$1». Сфотографуйте це вікно й надішліть тому, хто дав команду."
	echo "   Подробиці: $LOG"
	exit 1
}

applet_running() { pgrep -f "$1/Contents/MacOS/applet" >/dev/null; }

main() {
	mkdir -p "$HOME/Library/Logs" && exec 2>>"$LOG"
	echo "=== $(date '+%F %T') встановлення $VERSION" >&2

	TMP=$(mktemp -d) || fail "тимчасова папка"
	trap 'rm -rf "$TMP"' EXIT
	mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents" || fail "папки"

	echo "Завантажую «Світло»…"
	SRC="$TMP/svitlo.applescript"
	if [[ -n "$SVITLO_SRC" ]]; then
		cp "$SVITLO_SRC" "$SRC"   # локальна перевірка без GitHub
	else
		curl -fsSL --retry 3 "$REPO/svitlo.applescript" -o "$SRC"
	fi
	[[ -s "$SRC" ]] || fail "завантаження"

	# Зупинити попередню версію, якщо вона вже стоїть.
	launchctl bootout "$GUI/$ID" 2>/dev/null
	pkill -f "$APP/Contents/MacOS/applet"
	pkill -f "$OLD_APP/Contents/MacOS/applet"
	for i in {1..10}; do
		applet_running "$APP" || applet_running "$OLD_APP" || break
		sleep 0.5
	done
	rm -rf "$APP" "$OLD_APP"

	echo "Збираю програму…"
	osacompile -s -o "$APP" "$SRC" || fail "компіляція"

	PLIST="$APP/Contents/Info.plist"
	{
		plutil -replace LSUIElement -bool true "$PLIST" &&
		plutil -replace CFBundleIdentifier -string "$ID" "$PLIST" &&
		plutil -replace CFBundleName -string "Світло" "$PLIST" &&
		plutil -replace CFBundleDisplayName -string "Світло" "$PLIST" &&
		plutil -replace CFBundleShortVersionString -string "$VERSION" "$PLIST" &&
		plutil -replace CFBundleVersion -string "${VERSION//./}" "$PLIST" &&
		plutil -replace CFBundleDevelopmentRegion -string uk "$PLIST"
	} || fail "налаштування"
	plutil -remove CFBundleIconName "$PLIST" 2>/dev/null
	# osacompile додає запити доступу (камера, контакти…), які «Світлу» не потрібні.
	for key in $(plutil -p "$PLIST" | grep -o 'NS[A-Za-z]*UsageDescription'); do
		plutil -remove "$key" "$PLIST"
	done

	# Іконка програми: малює сам застосунок (makeIcon), тут лише нарізка розмірів.
	make_icon() {
		osascript -e 'on run a' -e 'tell (load script POSIX file (item 1 of a)) to makeIcon(item 2 of a)' -e 'end run' \
			"$APP/Contents/Resources/Scripts/main.scpt" "$TMP/icon.png" || return 1
		mkdir "$TMP/icon.iconset" || return 1
		for z in 16 32 128 256 512; do
			sips -z $z $z "$TMP/icon.png" --out "$TMP/icon.iconset/icon_${z}x${z}.png" || return 1
			sips -z $((z * 2)) $((z * 2)) "$TMP/icon.png" --out "$TMP/icon.iconset/icon_${z}x${z}@2x.png" || return 1
		done
		iconutil -c icns "$TMP/icon.iconset" -o "$APP/Contents/Resources/applet.icns" || return 1
		rm -f "$APP/Contents/Resources/Assets.car"
	}
	make_icon >/dev/null 2>&1 || echo "(іконка програми стандартна — це не заважає)"

	# Перший запуск: поставити ⚡ ближче до годинника.
	defaults read "$ID" "NSStatusItem Preferred Position $ID" >/dev/null 2>&1 ||
		defaults write "$ID" "NSStatusItem Preferred Position $ID" -float 200

	codesign --force --deep -s - "$APP" || fail "підпис"
	/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP"

	echo "Додаю автозапуск…"
	cat >"$AGENT" <<-EOF || fail "автозапуск"
	<?xml version="1.0" encoding="UTF-8"?>
	<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
	<plist version="1.0">
	<dict>
		<key>Label</key><string>$ID</string>
		<key>AssociatedBundleIdentifiers</key><array><string>$ID</string></array>
		<key>ProgramArguments</key><array><string>$APP/Contents/MacOS/applet</string></array>
		<key>RunAtLoad</key><true/>
		<!-- перезапуск лише після збою: «Закрити» в меню лишає програму закритою -->
		<key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
		<key>ThrottleInterval</key><integer>30</integer>
		<key>ProcessType</key><string>Interactive</string>
		<key>LimitLoadToSessionType</key><string>Aqua</string>
		<key>StandardErrorPath</key><string>$HOME/Library/Logs/Svitlo.err.log</string>
	</dict>
	</plist>
	EOF
	plutil -lint -s "$AGENT" || fail "автозапуск"

	launchctl enable "$GUI/$ID"
	for i in 1 2 3; do
		launchctl bootstrap "$GUI" "$AGENT" && break
		sleep 2
		launchctl bootout "$GUI/$ID"
	done
	launchctl print "$GUI/$ID" >/dev/null || fail "реєстрація в системі"

	for i in {1..20}; do
		applet_running "$APP" && break
		sleep 0.5
	done
	applet_running "$APP" || fail "запуск"

	echo "✅ Готово! Блискавка ⚡ — у рядку вгорі екрана, праворуч."
	echo "   Якщо Mac напише «Додано фонові об'єкти» — це нормально, це «Світло»."
}

# Весь скрипт спершу читається повністю, лише потім виконується:
# так безпечно запускати його через «curl … | zsh».
main </dev/null
