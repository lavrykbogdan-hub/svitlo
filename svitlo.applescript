-- «Світло»: плановий графік відключень у меню-барі Mac, Львівська обл.
-- Основне джерело: офіційний API Львівобленерго (api.loe.lviv.ua), текст «Група 4.1. Електроенергії немає з 08:00 до 12:00, з 19:30 до 22:00.»
-- Резерв: агрегатор UA Power Outages Monitor (ті самі дані ЛОЕ через сторонніх, із затримкою). Аварійних відключень (ГАВ) жодне джерело не показує.
-- Розібраний графік зберігається по датах (Application Support), тож без інтернету картка далі показує відомий графік на сьогодні.
-- Шкала: 48 слотів по 30 хв, 1 = світло є, 2 = відключення. Час — київський.
use AppleScript version "2.4"
use framework "Foundation"
use framework "AppKit"
use scripting additions

global theItem, theMenu, cacheDir, supportDir, lastHeadline, lastNote, lastTry, activityToken
property loeURL : "https://api.loe.lviv.ua/api/menus?page=1&type=photo-grafic"
property loeItemURL : "https://api.loe.lviv.ua/api/menu_items/"
property aggURL : "https://raw.githubusercontent.com/chaichuk/UA-power-outages-monitor/main/artifacts/last-message.json"
property groupList : {"1.1", "1.2", "2.1", "2.2", "3.1", "3.2", "4.1", "4.2", "5.1", "5.2", "6.1", "6.2"}
property jobLabel : "ua.family.svitlo"

on run
	if my anotherCopyRunning() then
		quit
		return
	end if
	set lib to POSIX path of (path to library folder from user domain)
	set cacheDir to lib & "Caches/ua.family.svitlo/"
	set supportDir to lib & "Application Support/ua.family.svitlo/"
	do shell script "mkdir -p " & quoted form of cacheDir & " " & quoted form of supportDir & "; f=~/Library/Logs/Svitlo.log; if [ -f \"$f\" ] && [ $(stat -f%z \"$f\") -gt 1000000 ]; then tail -c 200000 \"$f\" > \"$f.tmp\" && mv \"$f.tmp\" \"$f\"; fi; true"
	set lastHeadline to ""
	set lastNote to ""
	set lastTry to missing value
	-- без App Nap: таймер і нагадування мають спрацьовувати вчасно
	set activityToken to current application's NSProcessInfo's processInfo()'s beginActivityWithOptions:15728639 reason:"Графік відключень"
	set theItem to current application's NSStatusBar's systemStatusBar()'s statusItemWithLength:(current application's NSVariableStatusItemLength)
	theItem's setAutosaveName:"ua.family.svitlo"
	set theMenu to current application's NSMenu's alloc()'s init()
	theMenu's setAutoenablesItems:false
	theMenu's setDelegate:me
	theItem's setMenu:theMenu
	my setIcon("bolt", current application's NSColor's systemGrayColor())
	set nc to current application's NSWorkspace's sharedWorkspace()'s notificationCenter()
	nc's addObserver:me selector:"didWake:" |name|:(current application's NSWorkspaceDidWakeNotification) object:(missing value)
	try
		my importAll()
	on error errMsg
		my logOnce("помилка розбору кешу: " & errMsg)
	end try
	if my ageMinutes(cacheDir & "loe.json") ≥ 1.5 then my fetch()
	my performSelector:"tick:" withObject:(missing value) afterDelay:2
	my performSelector:"tick:" withObject:(missing value) afterDelay:15
	my performSelector:"tick:" withObject:(missing value) afterDelay:40
	-- щохвилинний таймер вирівняний на початок хвилини: червоний значок о 08:00:00, а не о 08:00:59
	set secNow to (do shell script "date +%S") as integer
	my performSelector:"startTimer:" withObject:(missing value) afterDelay:(61 - secNow)
	my welcome()
end run

on startTimer:x
	my tick:(missing value)
	current application's NSTimer's scheduledTimerWithTimeInterval:60 target:me selector:"tick:" userInfo:(missing value) repeats:true
end startTimer:

-- Повторне відкриття (Spotlight, клік по сповіщенню): показати картку біля курсора — на випадок, якщо значок сховав «чубчик»
on reopen
	try
		current application's NSApp's activateIgnoringOtherApps:true
		theMenu's popUpMenuPositioningItem:(missing value) atLocation:(current application's NSEvent's mouseLocation()) inView:(missing value)
	end try
end reopen

-- Лише одна копія: поступається та, що запустилась пізніше
on anotherCopyRunning()
	set mine to current application's NSRunningApplication's currentApplication()
	set myPid to (mine's processIdentifier()) as integer
	set myDate to mine's launchDate()
	set apps to current application's NSRunningApplication's runningApplicationsWithBundleIdentifier:jobLabel
	repeat with i from 0 to (apps's |count|()) - 1
		set o to (apps's objectAtIndex:i)
		set oPid to (o's processIdentifier()) as integer
		if oPid ≠ myPid then
			set od to o's launchDate()
			if od is missing value or myDate is missing value then
				if oPid < myPid then return true
			else
				set c to (od's compare:myDate) as integer
				if c = -1 then return true
				if c = 0 and oPid < myPid then return true
			end if
		end if
	end repeat
	return false
end anotherCopyRunning

on welcome()
	set ud to current application's NSUserDefaults's standardUserDefaults()
	if (ud's boolForKey:"welcomed") as boolean then return
	ud's setBool:true forKey:"welcomed"
	display notification "Блискавка ⚡ — вгорі справа в меню-барі. Сюди ж прийде нагадування за 15 хв до відключення." with title "«Світло» працює" subtitle "Львівська обл., група " & my groupName()
end welcome

on pref(k)
	set v to (current application's NSUserDefaults's standardUserDefaults()'s stringForKey:k)
	if v is missing value then return missing value
	return v as text
end pref

on groupName()
	set g to my pref("group")
	if g is missing value or g is not in groupList then return "4.1"
	return g
end groupName

on logLine(txt)
	do shell script "echo \"$(date '+%F %T')\" " & quoted form of txt & " >> ~/Library/Logs/Svitlo.log"
end logLine

on logOnce(txt)
	if txt is not lastNote then
		set lastNote to txt
		my logLine(txt)
	end if
end logOnce

-- Фонове завантаження: стиснення, унікальні тимчасові файли.
-- ЛОЕ: лише пункти «Today» і «Tomorrow» одним з'єднанням (~0,6 КБ, CDN їх не кешує, тож дані завжди свіжі). Якщо пункт зник або віддав не JSON —
-- повне меню (~2,3 МБ, з обходом кешу CDN), з якого importLOE запам'ятає нові номери пунктів.
-- Резерв: не частіше ніж раз на 5 хв, з ETag (304 лише оновлює час перевірки).
on fetch()
	set lastTry to current application's NSDate's |date|()
	set menuURL to my pref("loeURL")
	if menuURL is missing value then set menuURL to loeURL & "&_=" & (do shell script "echo $(( $(date +%s) / 300 ))")
	set idT to my pref("loeToday")
	if idT is missing value then set idT to "238"
	set idM to my pref("loeTomorrow")
	if idM is missing value then set idM to "256"
	do shell script "( f=" & quoted form of (cacheDir & "loe.json") & "; t=$(/usr/bin/mktemp -d \"$f.XXXXXX\") || exit 0; if /usr/bin/curl -fsSL --fail-early --compressed --max-time 20 -A 'Svitlo-mac/1.3' -o \"$t/a\" " & quoted form of (loeItemURL & idT) & " -o \"$t/b\" " & quoted form of (loeItemURL & idM) & " && /usr/bin/grep -q '\"@type\":\"MenuItems\"' \"$t/a\" && /usr/bin/grep -q '\"@type\":\"MenuItems\"' \"$t/b\"; then { printf '{\"hydra:member\":[{\"menuItems\":['; cat \"$t/a\"; printf ','; cat \"$t/b\"; printf ']}]}'; } > \"$t/n\"; else /usr/bin/curl -fsSL --compressed --max-time 25 -A 'Svitlo-mac/1.3' -o \"$t/n\" " & quoted form of menuURL & "; fi && [ -s \"$t/n\" ] && mv -f \"$t/n\" \"$f.new\"; rm -rf \"$t\" ) > /dev/null 2>&1 &"
	if my ageMinutes(cacheDir & "agg.json") < 4.5 then return
	set u to my pref("url")
	if u is missing value then set u to aggURL
	-- ETag кладеться поруч із .new; у кеш він потрапить лише разом із прийнятою відповіддю (promote)
	do shell script "( f=" & quoted form of (cacheDir & "agg.json") & "; p=$(/usr/bin/mktemp \"$f.XXXXXX\") || exit 0; c=$(/usr/bin/curl -fsSL --compressed --max-time 25 -A 'Svitlo-mac/1.3' --etag-compare \"$f.etag\" --etag-save \"$p.etag\" -w '%{http_code}' -o \"$p\" " & quoted form of u & "); rc=$?; if [ $rc -eq 0 ] && [ \"$c\" = 304 ]; then touch \"$f\"; rm -f \"$p\" \"$p.etag\"; elif [ $rc -eq 0 ] && [ -s \"$p\" ]; then rm -f \"$f.new.etag\"; [ -s \"$p.etag\" ] && mv -f \"$p.etag\" \"$f.new.etag\"; mv -f \"$p\" \"$f.new\"; rm -f \"$p.etag\"; else rm -f \"$p\" \"$p.etag\"; fi ) > /dev/null 2>&1 &"
end fetch

on secondsSinceTry()
	if lastTry is missing value then return 99999
	return -((lastTry's timeIntervalSinceNow()) as real)
end secondsSinceTry

on didWake:n
	my performSelector:"wakeFetch:" withObject:(missing value) afterDelay:5
	my performSelector:"wakeFetch:" withObject:(missing value) afterDelay:30
end didWake:

on wakeFetch:x
	my fetch()
	my performSelector:"tick:" withObject:(missing value) afterDelay:8
end wakeFetch:

on readJSON(p)
	set d to current application's NSData's dataWithContentsOfFile:p
	if d is missing value then return missing value
	set root to current application's NSJSONSerialization's JSONObjectWithData:d options:0 |error|:(missing value)
	if root is missing value then return missing value
	if not ((root's isKindOfClass:(current application's NSDictionary)) as boolean) then return missing value
	return root
end readJSON

-- .new → кеш, лише якщо це цілий JSON з потрібним масивом; одразу розбирається в сховище днів
on promote(nm, keyName)
	set p to cacheDir & nm & ".json"
	set np to p & ".new"
	set fm to current application's NSFileManager's defaultManager()
	if not ((fm's fileExistsAtPath:np) as boolean) then return
	set good to false
	set root to my readJSON(np)
	if root is not missing value then
		set arr to root's objectForKey:keyName
		if arr is not missing value then
			if (arr's isKindOfClass:(current application's NSArray)) as boolean then set good to true
		end if
	end if
	set ep to np & ".etag"
	if good then
		fm's removeItemAtPath:p |error|:(missing value)
		fm's moveItemAtPath:np toPath:p |error|:(missing value)
		-- ETag лише від прийнятої відповіді: ETag відкинутої дав би 304, і старий графік вдавав би щойно перевірений
		fm's removeItemAtPath:(p & ".etag") |error|:(missing value)
		fm's moveItemAtPath:ep toPath:(p & ".etag") |error|:(missing value)
		if nm is "loe" then
			my importLOE(root)
		else
			my importAgg(root)
		end if
	else
		fm's removeItemAtPath:ep |error|:(missing value)
		fm's removeItemAtPath:(p & ".bad") |error|:(missing value)
		fm's moveItemAtPath:np toPath:(p & ".bad") |error|:(missing value)
		my logOnce("відкинуто пошкоджені дані (" & nm & "), лишається попередній графік; відповідь — у " & nm & ".json.bad")
	end if
end promote

-- Хвилин від останньої успішної перевірки файлу; 99999, якщо файлу немає
on ageMinutes(p)
	set attrs to current application's NSFileManager's defaultManager()'s attributesOfItemAtPath:p |error|:(missing value)
	if attrs is missing value then return 99999
	return -((attrs's fileModificationDate()'s timeIntervalSinceNow()) as real) / 60
end ageMinutes

on fileClock(p)
	set attrs to current application's NSFileManager's defaultManager()'s attributesOfItemAtPath:p |error|:(missing value)
	if attrs is missing value then return "—"
	set f to current application's NSDateFormatter's alloc()'s init()
	f's setTimeZone:(my kyivZone())
	f's setDateFormat:"HH:mm"
	return (f's stringFromDate:(attrs's fileModificationDate())) as text
end fileClock

-- Сховище розібраних днів: ключ «група|рррр-мм-дд» → {s: 48 цифр, src: loe/agg, stamp: «станом на»}
on loadStore()
	set d to current application's NSMutableDictionary's dictionaryWithContentsOfFile:(supportDir & "days.plist")
	if d is missing value then set d to current application's NSMutableDictionary's dictionary()
	return d
end loadStore

on saveStore(d)
	set yKey to dkey of (my kyivParts(-1))
	set ks to (d's allKeys()) as list
	repeat with k in ks
		set kt to k as text
		if (count of kt) > 10 then
			if (text -10 thru -1 of kt) < yKey then (d's removeObjectForKey:kt)
		end if
	end repeat
	d's writeToFile:(supportDir & "days.plist") atomically:true
end saveStore

on listToString(L)
	set AppleScript's text item delimiters to ""
	return L as text
end listToString

on stringToList(s)
	set L to {}
	repeat with c in characters of s
		set end of L to (c as integer)
	end repeat
	return L
end stringToList

on importAll()
	set r to my readJSON(cacheDir & "loe.json")
	if r is not missing value then my importLOE(r)
	set r to my readJSON(cacheDir & "agg.json")
	if r is not missing value then my importAgg(r)
end importAll

-- ЛОЕ: пункти Today/Tomorrow розбираються за датою в тексті («на дд.мм.рррр»), а не за назвою
on importLOE(root)
	set g to my groupName()
	set members to root's objectForKey:"hydra:member"
	if members is missing value then return
	set d to my loadStore()
	repeat with i from 0 to (members's |count|()) - 1
		set mItems to ((members's objectAtIndex:i)'s objectForKey:"menuItems")
		if mItems is not missing value then
			repeat with k from 0 to (mItems's |count|()) - 1
				set mi to (mItems's objectAtIndex:k)
				set nm to (mi's objectForKey:"name") as text
				set raw to (mi's objectForKey:"rawHtml")
				-- номер пункту для легкого запиту в fetch(): так застосунок сам підхопить нові номери, якщо ЛОЕ перебудує меню
				if nm is "Today" or nm is "Tomorrow" then
					set iid to (mi's objectForKey:"id")
					if iid is not missing value then (current application's NSUserDefaults's standardUserDefaults()'s setObject:((iid as integer) as text) forKey:("loe" & nm))
				end if
				if raw is not missing value and (nm is "Today" or nm is "Tomorrow") then
					set txt to my plainText(raw as text)
					set dt to my rxFirst(txt, "Графік погодинних відключень на (\\d{2})\\.(\\d{2})\\.(\\d{4})")
					if dt is not missing value then
						set dk to (item 3 of dt) & "-" & (item 2 of dt) & "-" & (item 1 of dt)
						set stamp to my rxFirst(txt, "станом на (\\d{1,2}:\\d{2})")
						if stamp is missing value then
							set stamp to ""
						else
							set stamp to item 1 of stamp
						end if
						set L to my loeSlots(txt, g)
						set kk to g & "|" & dk
						if L is missing value then
							set ex to (d's objectForKey:kk)
							if ex is not missing value then
								if ((ex's objectForKey:"src") as text) is "loe" then (d's removeObjectForKey:kk)
							end if
							my logOnce("ЛОЕ: незнайомий формат графіка групи " & g & " на " & dk & " — беру резерв")
						else
							(d's setObject:(current application's NSDictionary's dictionaryWithObjects:{my listToString(L), "loe", stamp} forKeys:{"s", "src", "stamp"}) forKey:kk)
						end if
					end if
				end if
			end repeat
		end if
	end repeat
	my saveStore(d)
end importLOE

-- Резерв: лише для дат, яких ЛОЕ не дав
on importAgg(root)
	set g to my groupName()
	set regions to root's objectForKey:"regions"
	set reg to missing value
	repeat with i from 0 to (regions's |count|()) - 1
		set r to (regions's objectAtIndex:i)
		if ((r's objectForKey:"cpu") as text) is "lvivska-oblast" then set reg to r
	end repeat
	if reg is missing value then return
	set sch to reg's objectForKey:"schedule"
	if sch is missing value then return
	set dayMap to sch's objectForKey:g
	set d to my loadStore()
	repeat with dkName in {"date_today", "date_tomorrow"}
		set dk to (root's objectForKey:(dkName as text))
		if dk is not missing value then
			set dk to dk as text
			set L to my readDay(dayMap, dk)
			set kk to g & "|" & dk
			set ex to (d's objectForKey:kk)
			set loeHas to false
			if ex is not missing value then set loeHas to ((ex's objectForKey:"src") as text) is "loe"
			if L is not missing value and not loeHas then
				(d's setObject:(current application's NSDictionary's dictionaryWithObjects:{my listToString(L), "agg", ""} forKeys:{"s", "src", "stamp"}) forKey:kk)
			end if
		end if
	end repeat
	my saveStore(d)
end importAgg

-- Агрегатор: 1 = світло є; 2 і більше (можливе відключення) рахуємо як відключення
on readDay(dayMap, k)
	if dayMap is missing value then return missing value
	set slots to dayMap's objectForKey:k
	if slots is missing value then return missing value
	set L to {}
	repeat with i from 0 to 47
		set v to (slots's objectForKey:(my slotTime(i)))
		if v is missing value then return missing value
		set v to v as integer
		if v = 1 then
			set end of L to 1
		else if v ≥ 2 then
			set end of L to 2
		else
			return missing value
		end if
	end repeat
	return L
end readDay

on tick:t
	try
		my promote("loe", "hydra:member")
	on error errMsg
		my logOnce("помилка розбору ЛОЕ: " & errMsg)
	end try
	try
		my promote("agg", "regions")
	on error errMsg
		my logOnce("помилка розбору резерву: " & errMsg)
	end try
	-- кожні 2 хв: таймер щохвилинний, а файл з'являється на секунду-дві пізніше за запит, тому поріг 1,5
	if my ageMinutes(cacheDir & "loe.json") ≥ 1.5 and my secondsSinceTry() ≥ 60 then my fetch()
	set s to my calcState()
	my setIcon(iconName of s, iconColor of s)
	theItem's button()'s setToolTip:("Світло · група " & my groupName() & return & (headline of s))
	theItem's button()'s setAccessibilityLabel:("Світло, група " & my groupName() & ". " & (headline of s))
	if (headline of s) & (srcKind of s) is not lastHeadline then
		set lastHeadline to (headline of s) & (srcKind of s)
		my logLine("група " & my groupName() & ": " & (headline of s) & " [" & (srcName of s) & "]")
	end if
	my maybeNotify(s)
end tick:

on refresh:sender
	my fetch()
	my performSelector:"tick:" withObject:(missing value) afterDelay:4
end refresh:

on pickGroup:sender
	current application's NSUserDefaults's standardUserDefaults()'s setObject:(sender's title()) forKey:"group"
	my logLine("групу змінено на " & (sender's title() as text))
	my importAll()
	my tick:(missing value)
end pickGroup:

-- Автозапуск: launchd-агент; вимкнений агент не стартує при вході в систему
on loginEnabled()
	set r to do shell script "/bin/launchctl print-disabled gui/$(/usr/bin/id -u) 2>/dev/null | /usr/bin/grep -E '\"" & jobLabel & "\" => (disabled|true)' || true"
	return r is ""
end loginEnabled

on toggleLogin:sender
	if my loginEnabled() then
		do shell script "/bin/launchctl disable gui/$(/usr/bin/id -u)/" & jobLabel
		my logLine("автозапуск вимкнено")
	else
		do shell script "/bin/launchctl enable gui/$(/usr/bin/id -u)/" & jobLabel
		my logLine("автозапуск увімкнено")
	end if
end toggleLogin:

on quitApp:sender
	current application's NSApp's terminate:(missing value)
end quitApp:

on uninstallApp:sender
	current application's NSApp's activateIgnoringOtherApps:true
	try
		display dialog "Видалити «Світло» з цього Mac?" & return & return & "Блискавка зникне з рядка вгорі екрана й більше не запускатиметься." buttons {"Скасувати", "Видалити"} default button "Скасувати" cancel button "Скасувати" with title "Світло" with icon caution
	on error
		return
	end try
	set appPath to POSIX path of (path to me)
	set myPid to ((current application's NSProcessInfo's processInfo()'s processIdentifier()) as integer) as text
	do shell script "/bin/launchctl enable gui/$(/usr/bin/id -u)/" & jobLabel & "; /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u " & quoted form of appPath & " 2>/dev/null; /usr/bin/defaults delete " & jobLabel & " 2>/dev/null; /bin/rm -rf ~/Library/LaunchAgents/" & jobLabel & ".plist ~/Library/Caches/ua.family.svitlo ~/Library/Application\\ Support/ua.family.svitlo ~/Library/Logs/Svitlo.log ~/Library/Logs/Svitlo.err.log ~/Library/Logs/Svitlo-install.log ~/Library/Preferences/" & jobLabel & ".plist " & quoted form of appPath & "; for p in $(/usr/bin/pgrep -f " & quoted form of (appPath & "Contents/MacOS/applet") & "); do [ \"$p\" != " & myPid & " ] && kill \"$p\"; done; (sleep 1; /bin/launchctl bootout gui/$(/usr/bin/id -u)/" & jobLabel & ") > /dev/null 2>&1 & true"
	current application's NSApp's terminate:(missing value)
end uninstallApp:

on setIcon(n, c)
	theItem's button()'s setImage:(my symbolImage(n, c))
end setIcon

on symbolImage(n, c)
	set img to current application's NSImage's imageWithSystemSymbolName:n accessibilityDescription:"Світло"
	set cfg to current application's NSImageSymbolConfiguration's configurationWithPointSize:15 weight:(current application's NSFontWeightSemibold)
	set cfg to cfg's configurationByApplyingConfiguration:(current application's NSImageSymbolConfiguration's configurationWithPaletteColors:{c})
	set img to img's imageWithSymbolConfiguration:cfg
	img's setTemplate:false
	return img
end symbolImage

-- Іконка застосунку 1024×1024 (викликає інсталятор): темна плитка й м'ятна блискавка
on makeIcon(outPath)
	set img to current application's NSImage's alloc()'s initWithSize:{1024, 1024}
	img's lockFocus()
	set tile to current application's NSBezierPath's bezierPathWithRoundedRect:{{100, 100}, {824, 824}} xRadius:185 yRadius:185
	set grad to current application's NSGradient's alloc()'s initWithStartingColor:(current application's NSColor's colorWithSRGBRed:0.17 green:0.22 blue:0.29 alpha:1.0) endingColor:(current application's NSColor's colorWithSRGBRed:0.07 green:0.09 blue:0.13 alpha:1.0)
	grad's drawInBezierPath:tile angle:-90
	set b to current application's NSImage's imageWithSystemSymbolName:"bolt.fill" accessibilityDescription:"Світло"
	set cfg to current application's NSImageSymbolConfiguration's configurationWithPointSize:520 weight:(current application's NSFontWeightBold)
	set cfg to cfg's configurationByApplyingConfiguration:(current application's NSImageSymbolConfiguration's configurationWithPaletteColors:{my mint()})
	set b to b's imageWithSymbolConfiguration:cfg
	set bs to b's |size|()
	set bw to width of bs
	set bh to height of bs
	b's drawInRect:{{512 - bw / 2, 512 - bh / 2}, {bw, bh}}
	img's unlockFocus()
	set rep to current application's NSBitmapImageRep's imageRepWithData:(img's TIFFRepresentation())
	(rep's representationUsingType:(current application's NSBitmapImageFileTypePNG) |properties|:(missing value))'s writeToFile:outPath atomically:true
end makeIcon

on kyivZone()
	set tz to current application's NSTimeZone's timeZoneWithName:"Europe/Kyiv"
	if tz is missing value then set tz to current application's NSTimeZone's timeZoneWithName:"Europe/Kiev"
	return tz
end kyivZone

on kyivCal()
	set cal to current application's NSCalendar's alloc()'s initWithCalendarIdentifier:(current application's NSCalendarIdentifierGregorian)
	cal's setTimeZone:(my kyivZone())
	return cal
end kyivCal

-- Київська дата й поточний слот (0–47)
on kyivParts(dayOffset)
	set cal to my kyivCal()
	set d to cal's dateByAddingUnit:(current application's NSCalendarUnitDay) value:dayOffset toDate:(current application's NSDate's |date|()) options:0
	set f to current application's NSDateFormatter's alloc()'s init()
	f's setTimeZone:(cal's timeZone())
	f's setLocale:(current application's NSLocale's localeWithLocaleIdentifier:"uk_UA")
	f's setDateFormat:"yyyy-MM-dd|H|m|d MMMM"
	set AppleScript's text item delimiters to "|"
	set p to text items of ((f's stringFromDate:d) as text)
	set AppleScript's text item delimiters to ""
	return {dkey:item 1 of p, dslot:(item 2 of p as integer) * 2 + (item 3 of p as integer) div 30, dmin:(item 2 of p as integer) * 60 + (item 3 of p as integer), dlabel:item 4 of p}
end kyivParts

-- Хвилин до початку слота (0–95 від сьогоднішньої півночі) за справжнім годинником, з урахуванням переходу на літній час
on minutesUntil(slotIdx)
	set cal to my kyivCal()
	set dayOff to slotIdx div 48
	set sl to slotIdx mod 48
	set d to cal's dateByAddingUnit:(current application's NSCalendarUnitDay) value:dayOff toDate:(current application's NSDate's |date|()) options:0
	set target to cal's dateBySettingHour:(sl div 2) minute:((sl mod 2) * 30) |second|:0 ofDate:d options:0
	if target is missing value then return slotIdx * 30 - (dmin of (my kyivParts(0)))
	return round (((target's timeIntervalSinceNow()) as real) / 60) rounding up
end minutesUntil

on slotTime(i)
	if i = 48 then return "24:00"
	set m to (i mod 48) * 30
	return text -2 thru -1 of ("0" & (m div 60)) & ":" & text -2 thru -1 of ("0" & (m mod 60))
end slotTime

on rxAll(str, pat)
	set ns to current application's NSString's stringWithString:str
	set re to current application's NSRegularExpression's regularExpressionWithPattern:pat options:0 |error|:(missing value)
	set found to re's matchesInString:ns options:0 range:{0, ns's |length|()}
	set out to {}
	repeat with i from 0 to (found's |count|()) - 1
		set mt to (found's objectAtIndex:i)
		set grp to {}
		repeat with k from 1 to (mt's numberOfRanges()) - 1
			set rg to (mt's rangeAtIndex:k)
			-- група, що не брала участі в збігу, має location = NSNotFound
			if (location of rg) > (ns's |length|()) then
				set end of grp to ""
			else
				set end of grp to (ns's substringWithRange:rg) as text
			end if
		end repeat
		set end of out to grp
	end repeat
	return out
end rxAll

on rxFirst(str, pat)
	set r to my rxAll(str, pat)
	if r = {} then return missing value
	return item 1 of r
end rxFirst

on plainText(html)
	set ns to current application's NSString's stringWithString:html
	set ns to ns's stringByReplacingOccurrencesOfString:"<[^>]+>" withString:" " options:(current application's NSRegularExpressionSearch) range:{0, ns's |length|()}
	set ns to ns's stringByReplacingOccurrencesOfString:"&nbsp;" withString:" "
	set ns to ns's stringByReplacingOccurrencesOfString:"\\s+" withString:" " options:(current application's NSRegularExpressionSearch) range:{0, ns's |length|()}
	return ns as text
end plainText

-- Строгий розбір тексту групи: або «Електроенергія є.», або «Електроенергії немає з ГГ:ХХ до ГГ:ХХ[, з … до …].»
-- Будь-яке інше формулювання → missing value (тоді резерв), щоб не показати неправду
on loeSlots(txt, g)
	set AppleScript's text item delimiters to "."
	set gp to text items of g
	set AppleScript's text item delimiters to "\\."
	set gEsc to gp as text
	set AppleScript's text item delimiters to ""
	set hits to my rxAll(txt, "Група " & gEsc & "(?!\\d)\\.?\\s*(.*?)\\s*(?=Група \\d|$)")
	if (count hits) ≠ 1 then return missing value
	set gbody to item 1 of item 1 of hits
	set L to {}
	repeat 48 times
		set end of L to 1
	end repeat
	if (my rxFirst(gbody, "^(Електроенергія є)\\.?$")) is not missing value then return L
	set tm to "з ([01]?\\d|2[0-4]):([0-5]\\d) до ([01]?\\d|2[0-4]):([0-5]\\d)"
	if (my rxFirst(gbody, "^Електроенергії (немає) " & tm & "(, " & tm & ")*\\.?$")) is missing value then return missing value
	repeat with sp in my rxAll(gbody, tm)
		set a to (item 1 of sp as integer) * 2 + (item 2 of sp as integer) div 30
		set b to (item 3 of sp as integer) * 2 + ((item 4 of sp as integer) + 29) div 30
		if b = 0 then set b to 48
		if b > 48 then set b to 48
		if a > 47 or b ≤ a then return missing value
		repeat with k from a + 1 to b
			set item k of L to 2
		end repeat
	end repeat
	return L
end loeSlots

on runEnd(L, j)
	repeat while j ≤ (count L) and item j of L = 2
		set j to j + 1
	end repeat
	return j
end runEnd

on endLabel(L, e)
	if e ≥ 49 and e ≤ 50 and (count L) = 48 then return "24:00"
	if e = 49 then return "24:00"
	if e > (count L) then return "24:00"
	return my slotTime((e - 1) mod 48)
end endLabel

-- Стан для іконки, картки, журналу й нагадувань
on calcState()
	set gray to current application's NSColor's systemGrayColor()
	set res to {stage:"nodata", today:missing value, tomorrow:missing value, headline:"Немає графіка на сьогодні", iconName:"bolt", iconColor:gray, heroCap:"Графік ще не завантажено", heroColor:current application's NSColor's secondaryLabelColor(), big:"—", bigColor:current application's NSColor's tertiaryLabelColor(), sub:"Перевірте інтернет · повторю за хвилину", nextOff:-1, offKey:"", offTime:"", srcName:"Львівобленерго — ще не завантажено", srcKind:"none", offline:false, checkedTxt:"—"}
	set now to my kyivParts(0)
	set tmr to my kyivParts(1)
	set g to my groupName()
	set d to my loadStore()
	set eT to d's objectForKey:(g & "|" & (dkey of now))
	if eT is missing value then return res
	set t to my stringToList((eT's objectForKey:"s") as text)
	set srcK to (eT's objectForKey:"src") as text
	set stamp to (eT's objectForKey:"stamp") as text
	set tm to missing value
	set eM to d's objectForKey:(g & "|" & (dkey of tmr))
	if eM is not missing value then set tm to my stringToList((eM's objectForKey:"s") as text)
	set srcFile to cacheDir & srcK & ".json"
	set srcKind of res to srcK
	set checkedTxt of res to my fileClock(srcFile)
	if srcK is "loe" then
		set srcName of res to "Львівобленерго"
		if stamp is not "" then set srcName of res to "Львівобленерго, станом на " & stamp
	else
		set srcName of res to "резерв (може відставати від ЛОЕ)"
	end if
	set offline of res to (my ageMinutes(srcFile)) > 120
	set today of res to t
	set tomorrow of res to tm
	set allS to t
	if tm is not missing value then set allS to t & tm
	set s to (dslot of now) + 1
	set red to current application's NSColor's systemRedColor()
	set bigColor of res to current application's NSColor's labelColor()
	if item s of allS = 2 then
		set stage of res to "off"
		set k to s
		repeat while k > 1 and item (k - 1) of allS = 2
			set k to k - 1
		end repeat
		set e to my runEnd(allS, s)
		set iconName of res to "bolt.slash.fill"
		set iconColor of res to red
		set heroCap of res to "Зараз світла немає"
		set heroColor of res to red
		if e ≤ (count allS) or (e = 49 and tm is missing value) then
			set endTxt to my endLabel(allS, e)
			if e = 49 and tm is missing value then set endTxt to "24:00"
			set big of res to "до " & endTxt
			set headline of res to "За графіком світла немає до " & endTxt
			set sub of res to "увімкнуть через " & my dur(my minutesUntil(e - 1)) & ""
			if e = 49 and tm is missing value then set sub of res to "графіка на завтра ще немає"
			if e > 49 then
				set big of res to "до " & endTxt & " завтра"
				set headline of res to (headline of res) & " завтра"
			end if
		else
			set big of res to "з " & my slotTime(k - 1)
			set headline of res to "За графіком світла немає, кінець поки невідомий"
			set sub of res to "Коли дадуть світло — поки невідомо"
		end if
		return res
	end if
	set iconColor of res to current application's NSColor's systemGreenColor()
	set j to s
	repeat while j ≤ (count allS) and item j of allS = 1
		set j to j + 1
	end repeat
	if j ≤ (count allS) then
		set stage of res to "on"
		set e to my runEnd(allS, j)
		set startTxt to my slotTime((j - 1) mod 48)
		set dayWord to "сьогодні"
		if j > 48 then set dayWord to "завтра"
		set heroCap of res to "Світла не буде " & dayWord
		set heroColor of res to red
		set big of res to startTxt & " – " & my endLabel(allS, e)
		set nextOff of res to my minutesUntil(j - 1)
		set sub of res to "почнеться через " & my dur(nextOff of res)
		set headline of res to "Світла не буде " & dayWord & " з " & startTxt & " до " & my endLabel(allS, e)
		set offKey of res to g & "/" & (dkey of now) & "/" & (j - 1)
		set offTime of res to startTxt
	else
		set stage of res to "clear"
		set heroCap of res to "За графіком"
		set heroColor of res to my okGreen()
		set big of res to "Світло є"
		set bigColor of res to my okGreen()
		if tm is missing value then
			set headline of res to "Світло є · сьогодні відключень більше немає"
			set sub of res to "сьогодні більше не вимикатимуть"
		else
			set headline of res to "Світло є · ні сьогодні, ні завтра відключень немає"
			set sub of res to "ні сьогодні, ні завтра не вимикатимуть"
		end if
	end if
	return res
end calcState

on mint()
	return current application's NSColor's colorWithSRGBRed:0.37 green:0.82 blue:0.55 alpha:1.0
end mint

on isDark()
	set nm to (current application's NSApp's effectiveAppearance()'s bestMatchFromAppearancesWithNames:{"NSAppearanceNameAqua", "NSAppearanceNameDarkAqua"})
	if nm is missing value then return false
	return (nm as text) contains "Dark"
end isDark

-- Зелений для тексту: у світлій темі темніший, щоб читався (контраст ≥ 4.5:1)
on okGreen()
	if my isDark() then return my mint()
	return current application's NSColor's colorWithSRGBRed:0.1 green:0.5 blue:0.24 alpha:1.0
end okGreen

on dur(m)
	set m to m as integer
	if m < 0 then set m to 0
	set h to m div 60
	set mm to m mod 60
	if h = 0 then return (mm as text) & " хв"
	if mm = 0 then return (h as text) & " год"
	return (h as text) & " год " & (mm as text) & " хв"
end dur

-- Нагадування за ≤15 хв до відключення, один раз (пам'ятається й після перезапуску)
on maybeNotify(s)
	if nextOff of s > 0 and nextOff of s ≤ 15 then
		set ud to current application's NSUserDefaults's standardUserDefaults()
		set arr to ud's stringArrayForKey:"notified"
		if arr is missing value then set arr to current application's NSArray's array()
		if (arr's containsObject:(offKey of s)) as boolean then return
		set arr to arr's arrayByAddingObject:(offKey of s)
		if (arr's |count|()) > 30 then set arr to arr's subarrayWithRange:{(arr's |count|()) - 30, 30}
		ud's setObject:arr forKey:"notified"
		my logLine("нагадування: відключення через " & (nextOff of s) & " хв, о " & (offTime of s))
		display notification "Через " & (nextOff of s) & " хв, о " & (offTime of s) & " — за графіком групи " & my groupName() with title "Скоро вимкнуть світло"
	end if
end maybeNotify

-- Відключення дня як список {початок, кінець} у слотах (0–48)
on spansOf(L)
	set out to {}
	set i to 1
	repeat while i ≤ 48
		if item i of L = 2 then
			set e to i
			repeat while e ≤ 48 and item e of L = 2
				set e to e + 1
			end repeat
			set end of out to {i - 1, e - 1}
			set i to e
		else
			set i to i + 1
		end if
	end repeat
	return out
end spansOf

-- ===== Вигляд картки: стиль macOS (SF Rounded, «платівки» як у Пункті керування, крапки-маркери як у Календарі) =====

-- Шрифт системи; rounded — SF Rounded (як у віджетах Apple), mono — цифри однакової ширини
on uiFont(sz, wt, rounded, mono)
	if mono then
		set f to current application's NSFont's monospacedDigitSystemFontOfSize:sz weight:wt
	else
		set f to current application's NSFont's systemFontOfSize:sz weight:wt
	end if
	if rounded then
		set d to (f's fontDescriptor()'s fontDescriptorWithDesign:(current application's NSFontDescriptorSystemDesignRounded))
		if d is not missing value then set f to (current application's NSFont's fontWithDescriptor:d |size|:sz)
	end if
	return f
end uiFont

-- Заокруглена підкладка-«платівка» або кружечок (NSBox без рамки)
on roundRect(v, H, x, yTop, w, rh, r, clr)
	set bx to current application's NSBox's alloc()'s initWithFrame:{{x, H - yTop - rh}, {w, rh}}
	bx's setBoxType:4
	bx's setTitlePosition:0
	bx's setBorderWidth:0
	bx's setCornerRadius:r
	bx's setFillColor:clr
	bx's setContentViewMargins:{0, 0}
	v's addSubview:bx
	return bx
end roundRect

-- Liquid Glass (macOS 26+): справжнє системне скло; на старіших macOS — звичайна напівпрозора підкладка
on hasGlass()
	return (current application's NSClassFromString("NSGlassEffectView")) is not missing value
end hasGlass

on glassPanel(v, H, x, yTop, w, gh, r, tint, clearStyle)
	if my hasGlass() then
		set g to (current application's NSClassFromString("NSGlassEffectView"))'s alloc()'s initWithFrame:{{x, H - yTop - gh}, {w, gh}}
		g's setCornerRadius:r
		if clearStyle then g's setStyle:1
		if tint is not missing value then g's setTintColor:tint
		v's addSubview:g
		return g
	end if
	set c to my platterColor()
	if tint is not missing value then set c to tint
	return my roundRect(v, H, x, yTop, w, gh, r, c)
end glassPanel

on platterColor()
	if my isDark() then return current application's NSColor's colorWithWhite:1.0 alpha:0.07
	return current application's NSColor's colorWithWhite:0.0 alpha:0.045
end platterColor

on powerGreen()
	return current application's NSColor's systemGreenColor()
end powerGreen

on outRed()
	return current application's NSColor's systemRedColor()
end outRed

-- Шкала дня: суцільна капсула (зелене — світло, червоне — відключення), минуле притлумлене, «краплина» — зараз
on barImage(L, markSlot, w)
	set h to 16
	set img to current application's NSImage's alloc()'s initWithSize:{w, h}
	img's lockFocus()
	set sw to w / 48
	set barRect to {{0, 4}, {w, 8}}
	current application's NSGraphicsContext's saveGraphicsState()
	(current application's NSBezierPath's bezierPathWithRoundedRect:barRect xRadius:4 yRadius:4)'s addClip()
	set i to 0
	repeat while i < 48
		set stv to item (i + 1) of L
		set isPast to (markSlot ≥ 0 and (i + 1) ≤ markSlot)
		set j to i
		repeat while j < 48
			if item (j + 1) of L ≠ stv then exit repeat
			if (markSlot ≥ 0 and (j + 1) ≤ markSlot) ≠ isPast then exit repeat
			set j to j + 1
		end repeat
		if stv = 2 then
			set c to my outRed()
		else
			set c to my powerGreen()
		end if
		if isPast then set c to (c's colorWithAlphaComponent:0.3)
		c's |set|()
		current application's NSBezierPath's fillRect:{{i * sw, 4}, {(j - i) * sw, 8}}
		set i to j
	end repeat
	current application's NSGraphicsContext's restoreGraphicsState()
	if markSlot ≥ 0 and not (my hasGlass()) then
		set mx to markSlot * sw
		if mx < 7 then set mx to 7
		if mx > w - 7 then set mx to w - 7
		current application's NSGraphicsContext's saveGraphicsState()
		set sh to current application's NSShadow's alloc()'s init()
		sh's setShadowColor:(current application's NSColor's colorWithWhite:0.0 alpha:0.35)
		sh's setShadowBlurRadius:2.5
		sh's setShadowOffset:{0, -0.5}
		sh's |set|()
		current application's NSColor's whiteColor()'s |set|()
		(current application's NSBezierPath's bezierPathWithOvalInRect:{{mx - 6, 2}, {12, 12}})'s fill()
		current application's NSGraphicsContext's restoreGraphicsState()
	end if
	img's unlockFocus()
	return img
end barImage

on addLabel(v, H, txt, x, yTop, w, lh, fnt, clr, align)
	set f to current application's NSTextField's labelWithString:txt
	f's setFrame:{{x, H - yTop - lh}, {w, lh}}
	f's setFont:fnt
	f's setTextColor:clr
	f's setAlignment:align
	f's setLineBreakMode:(current application's NSLineBreakByTruncatingTail)
	v's addSubview:f
	return f
end addLabel

on sysFont(sz, wt)
	return current application's NSFont's systemFontOfSize:sz weight:wt
end sysFont

on dayHeight(L)
	set n to count (my spansOf(L))
	if n = 0 then set n to 1
	return 12 + 18 + 8 + 16 + 14 + 6 + n * 24 + 6
end dayHeight

-- Платівка дня: заголовок, шкала з годинами, далі кожне відключення окремим рядком з крапкою
on dayPlatter(v, H, yTop, P, iw, title, rightTxt, L, nowSlot)
	set ph to my dayHeight(L)
	my glassPanel(v, H, P, yTop, iw, ph, 18, missing value, false)
	set x to P + 12
	set w to iw - 24
	set sec to current application's NSColor's secondaryLabelColor()
	set ter to current application's NSColor's tertiaryLabelColor()
	set y to yTop + 12
	my addLabel(v, H, title, x, y, w, 18, my uiFont(13, current application's NSFontWeightSemibold, false, false), current application's NSColor's labelColor(), current application's NSTextAlignmentLeft)
	my addLabel(v, H, rightTxt, x, y, w, 18, my uiFont(12, 0, false, true), sec, current application's NSTextAlignmentRight)
	set y to y + 18 + 8
	set iv to current application's NSImageView's imageViewWithImage:(my barImage(L, nowSlot, w))
	iv's setFrame:{{x, H - y - 16}, {w, 16}}
	v's addSubview:iv
	-- «зараз» — скляна крапля над шкалою, як повзунок в iOS 26: крізь неї видно колір смуги
	if nowSlot ≥ 0 and (my hasGlass()) then
		set mx to nowSlot * w / 48
		if mx < 11 then set mx to 11
		if mx > w - 11 then set mx to w - 11
		my glassPanel(v, H, x + mx - 12, y - 4, 24, 24, 12, missing value, true)
	end if
	set y to y + 16
	set hf to my uiFont(10, current application's NSFontWeightMedium, false, true)
	repeat with hr in {0, 6, 12, 18, 24}
		set hx to x + (hr / 24) * w - 15
		set al to current application's NSTextAlignmentCenter
		if hr = 0 then
			set hx to x
			set al to current application's NSTextAlignmentLeft
		else if hr = 24 then
			set hx to x + w - 30
			set al to current application's NSTextAlignmentRight
		end if
		my addLabel(v, H, (hr as text), hx, y, 30, 14, hf, ter, al)
	end repeat
	set y to y + 14 + 6
	set spans to my spansOf(L)
	set spanLabels to {}
	if spans = {} then
		my roundRect(v, H, x + 1, y + 8, 8, 8, 4, my powerGreen())
		my addLabel(v, H, "Без відключень", x + 18, y + 2, w - 18, 20, my uiFont(14, current application's NSFontWeightMedium, true, false), current application's NSColor's labelColor(), current application's NSTextAlignmentLeft)
	else
		repeat with sp in spans
			set a to item 1 of sp
			set b to item 2 of sp
			set rangeTxt to my slotTime(a) & " – " & my slotTime(b)
			set end of spanLabels to rangeTxt
			set clr to current application's NSColor's labelColor()
			set dotC to my outRed()
			set noteTxt to my dur((b - a) * 30)
			set noteC to sec
			if nowSlot ≥ 0 and b ≤ nowSlot then
				set clr to ter
				set dotC to current application's NSColor's tertiaryLabelColor()
				set noteTxt to "минуло"
				set noteC to ter
			else if nowSlot ≥ 0 and a ≤ nowSlot then
				set noteTxt to "зараз"
				set noteC to current application's NSColor's whiteColor()
				my glassPanel(v, H, x + w - 58, y + 2, 58, 22, 11, my outRed(), false)
			end if
			my roundRect(v, H, x + 1, y + 8, 8, 8, 4, dotC)
			my addLabel(v, H, rangeTxt, x + 18, y + 2, w - 100, 20, my uiFont(15, current application's NSFontWeightSemibold, true, true), clr, current application's NSTextAlignmentLeft)
			if noteTxt is "зараз" then
				my addLabel(v, H, noteTxt, x + w - 58, y + 4, 58, 18, my uiFont(12, current application's NSFontWeightSemibold, false, false), noteC, current application's NSTextAlignmentCenter)
			else
				my addLabel(v, H, noteTxt, x + w - 90, y + 3, 90, 18, my uiFont(12, current application's NSFontWeightMedium, false, true), noteC, current application's NSTextAlignmentRight)
			end if
			set y to y + 24
		end repeat
	end if
	set AppleScript's text item delimiters to ", "
	if spanLabels = {} then
		iv's setAccessibilityLabel:(title & ": без відключень")
	else
		iv's setAccessibilityLabel:(title & ": відключення " & (spanLabels as text))
	end if
	set AppleScript's text item delimiters to ""
	return yTop + ph
end dayPlatter

-- Картка. Спершу будується на «високому» полотні, потім усе зсувається під справжню висоту
on makeCard(s)
	set W to 340
	set P to 12
	set iw to W - 2 * P
	set H to 2000
	set now to my kyivParts(0)
	set v to current application's NSView's alloc()'s initWithFrame:{{0, 0}, {W, H}}
	set L to current application's NSTextAlignmentLeft
	set R to current application's NSTextAlignmentRight
	set sec to current application's NSColor's secondaryLabelColor()
	set ter to current application's NSColor's tertiaryLabelColor()
	-- заголовок: кружечок стану з блискавкою, як модулі Пункту керування
	set y to 12
	set stC to iconColor of s
	if stage of s is "nodata" then set stC to current application's NSColor's systemGrayColor()
	my glassPanel(v, H, P + 2, y, 30, 30, 15, stC, false)
	set ic to current application's NSImageView's imageViewWithImage:(my symbolImage(iconName of s, current application's NSColor's whiteColor()))
	ic's setFrame:{{P + 2, H - y - 30}, {30, 30}}
	v's addSubview:ic
	my addLabel(v, H, "Група " & my groupName(), P + 42, y - 1, 180, 18, my uiFont(14, current application's NSFontWeightSemibold, false, false), current application's NSColor's labelColor(), L)
	if offline of s then
		my addLabel(v, H, "Без інтернету · дані на " & (checkedTxt of s), P + 42, y + 16, iw - 42, 16, my uiFont(11, current application's NSFontWeightMedium, false, true), current application's NSColor's systemOrangeColor(), L)
	else
		my addLabel(v, H, "Львівська область", P + 42, y + 16, 180, 16, my uiFont(11, 0, false, false), sec, L)
	end if
	set pill to "Світло є"
	set pillC to my okGreen()
	if stage of s is "off" then
		set pill to "Світла немає"
		set pillC to my outRed()
	else if stage of s is "nodata" then
		set pill to "Немає даних"
		set pillC to sec
	end if
	my addLabel(v, H, pill, P, y + 6, iw - 4, 18, my uiFont(13, current application's NSFontWeightSemibold, false, false), pillC, R)
	set y to y + 30 + 12
	-- головне: коли не буде світла
	set hh to 12 + 18 + 42 + 18 + 12
	-- головний блок — скло з легким відтінком стану
	set heroTint to missing value
	if stage of s is "off" then set heroTint to (my outRed())'s colorWithAlphaComponent:0.55
	if stage of s is "clear" then set heroTint to (my powerGreen())'s colorWithAlphaComponent:0.4
	my glassPanel(v, H, P, y, iw, hh, 20, heroTint, false)
	-- на кольоровому склі текст білий, як у тонованих віджетах iOS
	set capC to heroColor of s
	set bigC to bigColor of s
	set subC to sec
	if heroTint is not missing value then
		set capC to current application's NSColor's colorWithWhite:1.0 alpha:0.9
		set bigC to current application's NSColor's whiteColor()
		set subC to current application's NSColor's colorWithWhite:1.0 alpha:0.85
	end if
	my addLabel(v, H, heroCap of s, P + 14, y + 12, iw - 28, 18, my uiFont(13, current application's NSFontWeightSemibold, false, false), capC, L)
	my addLabel(v, H, big of s, P + 12, y + 30, iw - 24, 42, my uiFont(36, current application's NSFontWeightBold, true, true), bigC, L)
	my addLabel(v, H, sub of s, P + 14, y + 72, iw - 28, 18, my uiFont(12, current application's NSFontWeightMedium, false, true), subC, L)
	set y to y + hh
	if today of s is not missing value then
		set y to my dayPlatter(v, H, y + 8, P, iw, "Сьогодні", (dlabel of now) & " · зараз " & my slotClock(dmin of now), today of s, (dmin of now) / 30)
	end if
	if tomorrow of s is not missing value then
		set y to my dayPlatter(v, H, y + 8, P, iw, "Завтра", (dlabel of (my kyivParts(1))), tomorrow of s, -1)
	end if
	set y to y + 10
	set foot2 to "Плановий графік · аварійних відключень тут не видно"
	if stage of s is not "nodata" and not (offline of s) then set foot2 to "Перевірено о " & (checkedTxt of s) & " · аварійних відключень тут не видно"
	my addLabel(v, H, "Джерело: " & (srcName of s), P + 4, y, iw - 8, 14, my uiFont(10.5, 0, false, true), ter, L)
	my addLabel(v, H, foot2, P + 4, y + 14, iw - 8, 14, my uiFont(10.5, 0, false, true), ter, L)
	set y to y + 28 + 10
	-- зсув під справжню висоту
	set realH to y
	repeat with sv in (v's subviews() as list)
		set fr to sv's frame()
		set ox to item 1 of item 1 of fr
		set oy to item 2 of item 1 of fr
		(sv's setFrameOrigin:{ox, oy - (H - realH)})
	end repeat
	v's setFrameSize:{W, realH}
	v's setAccessibilityElement:true
	v's setAccessibilityRole:(current application's NSAccessibilityStaticTextRole)
	v's setAccessibilityLabel:((heroCap of s) & ": " & (big of s) & ". " & (sub of s))
	return v
end makeCard

on slotClock(m)
	return text -2 thru -1 of ("0" & (m div 60)) & ":" & text -2 thru -1 of ("0" & (m mod 60))
end slotClock

on menuNeedsUpdate:m
	theMenu's removeAllItems()
	try
		set s to my calcState()
		set card to theMenu's addItemWithTitle:"" action:(missing value) keyEquivalent:""
		card's setView:(my makeCard(s))
	on error errMsg
		theMenu's removeAllItems()
		theMenu's addItemWithTitle:"Не вдалося показати графік" action:(missing value) keyEquivalent:""
		my logOnce("помилка картки: " & errMsg)
	end try
	theMenu's addItem:(current application's NSMenuItem's separatorItem())
	set r to theMenu's addItemWithTitle:"Оновити графік" action:"refresh:" keyEquivalent:"r"
	r's setTarget:me
	set gi to theMenu's addItemWithTitle:("Група " & my groupName()) action:(missing value) keyEquivalent:""
	set gm to current application's NSMenu's alloc()'s init()
	repeat with g in groupList
		set x to (gm's addItemWithTitle:(g as text) action:"pickGroup:" keyEquivalent:"")
		(x's setTarget:me)
		if (g as text) is (my groupName()) then (x's setState:1)
	end repeat
	gi's setSubmenu:gm
	theMenu's addItem:(current application's NSMenuItem's separatorItem())
	set li to theMenu's addItemWithTitle:"Відкривати після перезавантаження" action:"toggleLogin:" keyEquivalent:""
	li's setTarget:me
	if my loginEnabled() then (li's setState:1)
	set q to theMenu's addItemWithTitle:"Закрити «Світло»" action:"quitApp:" keyEquivalent:"q"
	q's setTarget:me
	q's setToolTip:"Закриє «Світло». Якщо автозапуск увімкнено — з'явиться знову після перезавантаження."
	set u to theMenu's addItemWithTitle:"Видалити «Світло»…" action:"uninstallApp:" keyEquivalent:""
	u's setTarget:me
end menuNeedsUpdate:
