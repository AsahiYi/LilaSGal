#!/bin/bash
set -u
cd /Users/asahi/.cache/shinki-krkr2-work/src || exit 1
echo '=== tjsInterCodeExec.cpp 1460-1500 ==='
sed -n '1460,1500p' cpp/core/tjs2/tjsInterCodeExec.cpp
echo '=== ScriptMgnIntf.cpp 400-500 (init) ==='
sed -n '400,500p' cpp/core/base/ScriptMgnIntf.cpp
echo '=== TVPScriptEngine new/delete/assign ==='
grep -rn --include='*.cpp' -E 'TVPScriptEngine *=|delete TVPScriptEngine|TVPScriptEngine->(Release|Shutdown|Cleanup)|TVPUninitScriptEngine|TVPInitScriptEngine' cpp shinki | head -30
echo '=== GetGlobal / global object creation in tjs.cpp ==='
grep -n -E 'Global *=|GetGlobal|TJSCreateGlobal|new tTJSCustomObject' cpp/core/tjs2/tjs.cpp | head -20
echo DONE
