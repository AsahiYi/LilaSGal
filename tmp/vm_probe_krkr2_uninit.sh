#!/bin/bash
set -u
cd /Users/asahi/.cache/shinki-krkr2-work/src || exit 1
echo '=== ScriptMgnIntf.cpp 370-400 (statics) ==='
sed -n '370,400p' cpp/core/base/ScriptMgnIntf.cpp
echo '=== ScriptMgnIntf.cpp 580-620 (uninit/reinit) ==='
sed -n '580,620p' cpp/core/base/ScriptMgnIntf.cpp
echo '=== TVPScriptEngineInit refs ==='
grep -rn --include='*.cpp' --include='*.h' 'TVPScriptEngineInit' cpp shinki
echo '=== SysInitIntf.cpp 40-100 ==='
sed -n '40,100p' cpp/core/base/SysInitIntf.cpp
echo '=== NativeSession.cpp 520-560 ==='
sed -n '520,560p' shinki/native/NativeSession.cpp
echo '=== tjs.cpp 120-140, 200-250 ==='
sed -n '120,140p;200,250p' cpp/core/tjs2/tjs.cpp
echo DONE
exit 0
