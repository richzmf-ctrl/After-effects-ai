cd "$(dirname "${BASH_SOURCE[0]}")/.."
mkdir -p build
[ -d ZMFAfterFXStudio.xcodeproj ] || ./Scripts/bootstrap.sh
# Newest installed simulator with the requested name.
simulator() {
  xcrun simctl list devices available -j | python3 -c '
import json,sys,re
name=sys.argv[1]; best=None
for rt,ds in json.load(sys.stdin)["devices"].items():
    m=re.search(r"iOS-(\d+)-(\d+)",rt)
    for d in ds:
        if m and d["name"]==name:
            k=(int(m[1]),int(m[2]))
            if best is None or k>best[0]: best=(k,d["udid"])
print(best[1] if best else "")' "${SIMULATOR:-iPhone 16 Pro}"
}
# Runs xcodebuild with the full log in build/, showing only what matters.
xcb() {
  local log="build/$1.log"; shift
  set +e; xcodebuild "$@" 2>&1 | tee "$log" | grep --line-buffered -E "^(Test Case|STEP|MATCH|FORMAT|FLOW)|Restarting after"; local code=${PIPESTATUS[0]}; set -e
  grep -E "(error|warning: unre|: failed|passed \(|failed \(|\*\* |Executed|MATCH|FORMAT|FLOW)" "$log" | sort -u | head -150 || true
  [ $code -eq 0 ] || { echo "---- end of $log"; tail -30 "$log"; }
  return $code
}
