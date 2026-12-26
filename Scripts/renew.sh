#!/bin/zsh
# Keeps Luthier working on an iPhone and iPad signed with a free Apple ID, whose signature lasts seven days:
# signs it again in time and installs it over Wi-Fi. Data on the device stays.
#
#   Scripts/renew.sh setup TEAM DEVICE...   checks every hour in the background while the Mac is awake
#   Scripts/renew.sh status                 until when each device is signed
#   Scripts/renew.sh now                    renews at once
#   Scripts/renew.sh remove                 stops the background checks
#
# TEAM is the ten-character team ID in Xcode; DEVICE is the UDID from `xcrun devicectl list devices`.
# The team and devices are kept outside the repository. What is installed is the committed state of the main branch.
set -u
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
REPO=${0:A:h:h}; HOME_DIR="$HOME/Library/Application Support/Luthier Renewal"; WORK="$HOME/Library/Caches/Luthier Renewal"
LABEL=app.luthier.renewal; AGENT="$HOME/Library/LaunchAgents/$LABEL.plist"; ID=app.luthier.reader
APP="$WORK/build/Build/Products/Release-iphoneos/Luthier.app"; PROFILES="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
DAY=86400
zmodload zsh/datetime

say() { print -r -- "$(date '+%F %T')  $*" }
field() { security cms -D -i "$1" 2>/dev/null | plutil -extract "$2" raw - 2>/dev/null }
# Seconds since 1970 when a provisioning profile ends, or 0.
ends() { local d=$(field "$1" ExpirationDate); [[ -n $d ]] && date -juf %Y-%m-%dT%H:%M:%SZ "$d" +%s 2>/dev/null || print 0 }
signed_until() { cat "$HOME_DIR/$1" 2>/dev/null || print 0 }
config() { [[ -f "$HOME_DIR/config" ]] || { print "Not set up. See the top of $0."; exit 1 }; source "$HOME_DIR/config" }

# Signs the app anew. Xcode goes on using a profile until it ends, so the old one is put aside first.
build() {
    local aside="$WORK/aside" f
    rm -rf "$WORK/source" "$aside"; mkdir -p "$WORK/source" "$aside"
    git -C "$REPO" archive main | tar -x -C "$WORK/source" || return 1
    for f in "$PROFILES"/*.mobileprovision(N); do [[ $(field "$f" Entitlements.application-identifier) == *.$ID ]] && mv "$f" "$aside/"; done
    if xcodebuild -project "$WORK/source/iOS/Luthier.xcodeproj" -scheme Luthier -configuration Release -destination generic/platform=iOS \
        -derivedDataPath "$WORK/build" -allowProvisioningUpdates DEVELOPMENT_TEAM=$TEAM build > "$WORK/build.log" 2>&1; then return 0; fi
    mv -n "$aside"/*.mobileprovision(N) "$PROFILES/" 2>/dev/null
    say "Signing failed: $(grep -m1 error: "$WORK/build.log")"; return 1
}

# Prints why a device was not renewed, or nothing.
renew() {
    local d=$1 left=$2 lock
    lock=$(xcrun devicectl device info lockState --timeout 25 --device $d 2>/dev/null) || { print "not reachable"; return }
    # Installing closes the app, so it waits while someone may be reading, unless time runs short.
    if (( ! force && left > 1.5 * DAY )) && [[ $lock == *"passcodeRequired: false"* ]] &&
        xcrun devicectl device info processes --timeout 25 --device $d 2>/dev/null | grep -q /Luthier.app/; then print "in use"; return; fi
    if (( $(ends "$APP/embedded.mobileprovision") < EPOCHSECONDS + 6 * DAY || (force && ! built) )); then
        build >&2 || { print "signing failed"; return }
    fi
    xcrun devicectl device install app --timeout 180 --device $d "$APP" > "$WORK/install.log" 2>&1 || { print "installing failed: $(grep -m1 -i error "$WORK/install.log")"; return }
    ends "$APP/embedded.mobileprovision" > "$HOME_DIR/$d"
}

run() {
    config; mkdir -p "$WORK"
    # The system lets go of the lock when the script ends, however it ends.
    zmodload zsh/system; : >> "$WORK/lock"; zsystem flock -t 0 "$WORK/lock" 2>/dev/null || { say "Already running."; exit 0 }
    local d left why until
    for d in $DEVICES; do
        left=$(( $(signed_until $d) - EPOCHSECONDS ))
        # Not known yet: due, but not pressing.
        (( left < -365 * DAY )) && left=$(( 3 * DAY ))
        (( force || left < 4 * DAY )) || continue
        why=$(renew $d $left)
        built=1
        if [[ -z $why ]]; then until=$(signed_until $d); say "$d renewed until $(date -r $until '+%F %H:%M')"; continue; fi
        say "$d not renewed: $why"
        if (( left < 2 * DAY )) && [[ $(cat "$HOME_DIR/told" 2>/dev/null) != $(date +%F) ]]; then
            date +%F > "$HOME_DIR/told"
            local text="Bring your iPhone or iPad to the same Wi-Fi as this Mac and unlock it once. Its signature is about to run out."
            [[ $why == signing* ]] && text="Open Xcode, then Settings, and check that your Apple ID is still signed in."
            osascript -e "display notification \"$text\" with title \"Luthier could not be renewed\"" > /dev/null 2>&1
        fi
    done
}

force=0; built=0
case ${1:-} in
setup)
    [[ ${2:-} =~ '^[A-Z0-9]{10}$' && $# -ge 3 ]] || { print "Usage: $0 setup TEAM DEVICE..."; exit 1 }
    mkdir -p "$HOME_DIR" "$WORK" "${AGENT:h}"; print -r -- "TEAM=$2; DEVICES=(${@:3})" > "$HOME_DIR/config"
    rm -f "$AGENT"
    plutil -create xml1 "$AGENT"
    plutil -insert Label -string $LABEL "$AGENT"
    plutil -insert ProgramArguments -json '[]' "$AGENT"
    for a in /bin/zsh "$REPO/Scripts/renew.sh" run; do plutil -insert ProgramArguments -string "$a" -append "$AGENT"; done
    plutil -insert StartInterval -integer 3600 "$AGENT"; plutil -insert RunAtLoad -bool true "$AGENT"
    for k in StandardOutPath StandardErrorPath; do plutil -insert $k -string "$HOME_DIR/log.txt" "$AGENT"; done
    launchctl bootout gui/$UID/$LABEL 2>/dev/null; sleep 1
    launchctl bootstrap gui/$UID "$AGENT" && print "On. The log is in $HOME_DIR/log.txt" ;;
status)
    config; launchctl print gui/$UID/$LABEL > /dev/null 2>&1 && print "Background checks are on." || print "Background checks are off."
    for d in $DEVICES; do t=$(signed_until $d); print "$d  $( (( t )) && date -r $t '+signed until %F %H:%M' || print 'not renewed yet')"; done ;;
run) run ;;
now) force=1; run ;;
remove) launchctl bootout gui/$UID/$LABEL 2>/dev/null; rm -f "$AGENT"; print "Off. Apps already installed work until their signature ends." ;;
*) sed -n '2,11s/^# \{0,1\}//p' $0 ;;
esac
