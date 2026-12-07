#!/bin/zsh
# Повністю видаляє «Світло»: програму, автозапуск, кеш, налаштування й журнали.
#
#   zsh -c "$(curl -fsSL https://raw.githubusercontent.com/lavrykbogdan-hub/svitlo/main/uninstall.sh)"
#
# Те саме робить пункт меню ⚡ → «Видалити «Світло»…».

ID=ua.family.svitlo
GUI="gui/$(id -u)"

launchctl bootout "$GUI/$ID" 2>/dev/null
launchctl enable "$GUI/$ID" 2>/dev/null   # прибрати запис про вимкнення
pkill -f "Applications/Світло.app/Contents/MacOS/applet"
pkill -f "Applications/Svitlo.app/Contents/MacOS/applet"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
	-u "$HOME/Applications/Світло.app" 2>/dev/null
defaults delete "$ID" 2>/dev/null

rm -rf \
	"$HOME/Applications/Світло.app" \
	"$HOME/Applications/Svitlo.app" \
	"$HOME/Library/LaunchAgents/$ID.plist" \
	"$HOME/Library/Caches/$ID" \
	"$HOME/Library/Application Support/$ID" \
	"$HOME/Library/Preferences/$ID.plist" \
	"$HOME/Library/Logs/Svitlo.log" \
	"$HOME/Library/Logs/Svitlo.err.log" \
	"$HOME/Library/Logs/Svitlo-install.log"

echo "«Світло» видалено."
